//! The embedded core (iPhone and iPad, `docs/plan/2026-11-28-ios-ipad.md`): the agent core
//! runs on its own thread inside the app process. Calls go in through a channel, not the IPC
//! socket (an app container path is too long for a Unix socket, spike S5). The calls and
//! replies are the same JSON as the IPC, plus [`crate::ipc::EMBED_CALLS`].
//!
//! The app and its Share Extension share one state folder. The lock file lets only one of
//! them run the core at a time: the second start fails with "already running".

use std::path::PathBuf;
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread::JoinHandle;
use std::time::Duration;

use serde_json::{Value, json};
use tokio::sync::{mpsc, oneshot};

use crate::agent::{Core, Embed, StartError};
use crate::ipc::{Event, Incoming, IpcError, Request};
use crate::profile::Profile;

/// A running embedded core.
pub struct Embedded {
    tx: mpsc::Sender<Incoming>,
    events_tx: mpsc::UnboundedSender<Event>,
    events_rx: Mutex<mpsc::UnboundedReceiver<Event>>,
    next_id: AtomicU64,
    thread: Mutex<Option<JoinHandle<()>>>,
}

impl Embedded {
    /// Start the core. `profile` is [`Profile::embedded`] in the app, or a test profile in
    /// tests (then the test switches apply, for example loopback). Returns when the core is
    /// ready for calls, or with the reason it could not start.
    pub fn start(profile: Profile, embed: Embed) -> Result<Embedded, StartError> {
        let dir = profile.state_dir();
        std::fs::create_dir_all(&dir).map_err(|e| StartError(format!("state folder: {e}")))?;
        let (tx, rx) = mpsc::channel(64);
        let (events_tx, events_rx) = mpsc::unbounded_channel();
        let (ready_tx, ready_rx) = std::sync::mpsc::channel::<Result<(), StartError>>();
        let thread = std::thread::Builder::new()
            .name("uc-core".into())
            .spawn(move || run(profile, dir, embed, rx, ready_tx))
            .map_err(|e| StartError(format!("thread: {e}")))?;
        match ready_rx.recv() {
            Ok(Ok(())) => Ok(Embedded {
                tx,
                events_tx,
                events_rx: Mutex::new(events_rx),
                next_id: AtomicU64::new(1),
                thread: Mutex::new(Some(thread)),
            }),
            Ok(Err(e)) => {
                let _ = thread.join();
                Err(e)
            }
            Err(_) => {
                let _ = thread.join();
                Err(StartError("the core stopped while starting".into()))
            }
        }
    }

    /// One call, blocking until the reply. Never call it from inside a tokio runtime.
    /// `pair.join` replies only when pairing ends (up to about 20 s).
    pub fn call(&self, call: &str, params: Value) -> Result<Value, IpcError> {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        let (reply, reply_rx) = oneshot::channel();
        let inc = Incoming {
            req: Request {
                id,
                call: call.into(),
                params,
            },
            reply,
            events: self.events_tx.clone(),
        };
        if self.tx.blocking_send(inc).is_err() {
            return Err(IpcError::new("stopped", "The core is not running."));
        }
        let r = reply_rx
            .blocking_recv()
            .map_err(|_| IpcError::new("stopped", "The core is not running."))?;
        if r.ok {
            Ok(r.result.unwrap_or(Value::Null))
        } else {
            Err(r
                .error
                .unwrap_or_else(|| IpcError::new("unknown", "Unknown error.")))
        }
    }

    /// The next event after a `subscribe` call, if one is waiting.
    pub fn try_event(&self) -> Option<Event> {
        self.events_rx.lock().ok()?.try_recv().ok()
    }

    /// Stop the core and wait for its thread (at most a few seconds: links close, state is
    /// saved).
    pub fn stop(&self) {
        let _ = self.call("quit", json!({}));
        if let Some(t) = self.thread.lock().ok().and_then(|mut t| t.take()) {
            let _ = t.join();
        }
    }
}

impl Drop for Embedded {
    fn drop(&mut self) {
        self.stop();
    }
}

fn run(
    profile: Profile,
    dir: PathBuf,
    embed: Embed,
    rx: mpsc::Receiver<Incoming>,
    ready: std::sync::mpsc::Sender<Result<(), StartError>>,
) {
    let lock = match std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .open(dir.join("agent.lock"))
    {
        Ok(l) => l,
        Err(e) => {
            let _ = ready.send(Err(StartError(format!("lock file: {e}"))));
            return;
        }
    };
    if lock.try_lock().is_err() {
        let _ = ready.send(Err(StartError("already running".into())));
        return;
    }
    crate::log::init(&dir, profile.is_test());
    let rt = match tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .thread_name("uc-core")
        .build()
    {
        Ok(rt) => rt,
        Err(e) => {
            let _ = ready.send(Err(StartError(format!("runtime: {e}"))));
            return;
        }
    };
    rt.block_on(async move {
        tracing::info!(
            version = env!("CARGO_PKG_VERSION"),
            os = std::env::consts::OS,
            device_type = embed.device_type,
            "embedded core starting"
        );
        let (pair_tx, pair_rx) = mpsc::unbounded_channel();
        let (wake_tx, wake_rx) = mpsc::unbounded_channel();
        match Core::new(profile, dir, pair_tx, wake_tx, Some(embed)) {
            Ok(mut core) => {
                let _ = ready.send(Ok(()));
                core.main(rx, pair_rx, wake_rx).await;
            }
            Err(e) => {
                tracing::error!(error = %e.0, "embedded core could not start");
                let _ = ready.send(Err(e));
            }
        }
    });
    rt.shutdown_timeout(Duration::from_secs(2));
    drop(lock);
}
