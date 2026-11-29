//! UniFFI bindings for the iPhone and iPad app (`docs/plan/2026-11-28-ios-ipad.md`, PR 3).
//!
//! The app gets one object, [`UcCore`]: the embedded agent core (`uc_agent::embed`) with the
//! app's Bonjour results fed in through [`UcCore::bonjour_found`]. Calls take and return the
//! same JSON as the desktop IPC (`docs/agent.md`, "Embedded core"), so the Swift side stays a
//! thin typed layer and the core's rules live in one place.
//!
//! Android can use the same object later (Kotlin bindings from the same crate).

use std::net::IpAddr;
use std::path::PathBuf;
use std::sync::Arc;

use serde_json::Value;
use uc_agent::agent::Embed;
use uc_agent::embed::Embedded;
use uc_agent::profile::Profile;
use uc_net::{BridgeDiscovery, Found};

uniffi::setup_scaffolding!();

/// Why a start or a call failed. `code` is the IPC error code (`docs/agent.md`), for example
/// `wrong-code`, `no-member-online` or `already-running`.
#[derive(Debug, uniffi::Error)]
pub enum UcError {
    Failed { code: String, message: String },
}

impl std::fmt::Display for UcError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            UcError::Failed { code, message } => write!(f, "{code}: {message}"),
        }
    }
}

impl std::error::Error for UcError {}

/// Test switches for the Simulator and host tests (loopback, fast timers, file keys). The
/// real app passes `None`.
#[derive(Debug, Clone, uniffi::Record)]
pub struct TestOptions {
    /// A test profile name (1 to 32 of a-z, 0-9, -).
    pub profile: String,
    /// Bind only this loopback address, no discovery.
    pub loopback: Option<String>,
}

/// What the app passes at start.
#[derive(Debug, Clone, uniffi::Record)]
pub struct StartOptions {
    /// The state folder, in the App Group container (shared with the Share Extension).
    pub state_dir: String,
    /// 4 iPhone, 5 iPad (protocol 4.7).
    pub device_type: u8,
    /// `UIDevice.current.name`, used until the user renames this device.
    pub name: String,
    /// The Keychain access group shared by the app and the extension.
    pub keychain_group: Option<String>,
    /// `None` in the real app.
    pub test: Option<TestOptions>,
}

/// The running core.
#[derive(uniffi::Object)]
pub struct UcCore {
    core: Embedded,
    bonjour: Arc<BridgeDiscovery>,
}

#[uniffi::export]
impl UcCore {
    /// Start the core. Returns when it is ready for calls. Fails with `already-running` when
    /// the app or the extension already runs it on this state folder.
    #[uniffi::constructor]
    pub fn start(opts: StartOptions) -> Result<Arc<UcCore>, UcError> {
        if !matches!(opts.device_type, 4 | 5) {
            return Err(failed(
                "bad-params",
                "device_type must be 4 (iPhone) or 5 (iPad).",
            ));
        }
        let dir = PathBuf::from(&opts.state_dir);
        let profile = match &opts.test {
            None => Profile::embedded(dir),
            Some(t) => {
                let mut p = Profile::test(&t.profile, dir)
                    .map_err(|e| failed("bad-params", &e.to_string()))?;
                p.test_vars.insert("UCLIP_TEST_FAST".into(), "1".into());
                p.test_vars
                    .insert("UCLIP_TEST_KEYSTORE".into(), "file".into());
                if let Some(ip) = &t.loopback {
                    p.test_vars.insert("UCLIP_TEST_LOOPBACK".into(), ip.clone());
                }
                p
            }
        };
        let bonjour = Arc::new(BridgeDiscovery::new());
        let embed = Embed {
            device_type: opts.device_type,
            name: opts.name,
            discovery: Some(bonjour.clone()),
            keychain_group: opts.keychain_group,
        };
        let core = Embedded::start(profile, embed).map_err(|e| {
            let code = if e.0 == "already running" {
                "already-running"
            } else {
                "start"
            };
            failed(code, &e.0)
        })?;
        Ok(Arc::new(UcCore { core, bonjour }))
    }

    /// One call with JSON params; the JSON result. Blocks until the reply (`pair.join` takes
    /// up to about 20 s), so call it off the main thread.
    pub fn call(&self, method: String, params_json: String) -> Result<String, UcError> {
        let params: Value = if params_json.trim().is_empty() {
            Value::Object(Default::default())
        } else {
            serde_json::from_str(&params_json)
                .map_err(|_| failed("bad-params", "The params are not JSON."))?
        };
        self.core
            .call(&method, params)
            .map(|v| v.to_string())
            .map_err(|e| UcError::Failed {
                code: e.code,
                message: e.message,
            })
    }

    /// The next event after a `subscribe` call, as JSON `{"event": ..., "data": ...}`.
    pub fn next_event(&self) -> Option<String> {
        self.core
            .try_event()
            .and_then(|e| serde_json::to_string(&e).ok())
    }

    /// A Bonjour service the app resolved. `pairing`: `_uclip-pair._udp`, else `_uclip._udp`.
    /// Addresses that do not parse are dropped; the core applies the LAN rule to the rest.
    pub fn bonjour_found(&self, pairing: bool, instance: String, port: u16, addrs: Vec<String>) {
        let addrs: Vec<IpAddr> = addrs.iter().filter_map(|a| parse_ip(a)).collect();
        if addrs.is_empty() || port == 0 {
            return;
        }
        self.bonjour.found(
            pairing,
            Found {
                instance,
                addrs,
                port,
            },
        );
    }

    /// Stop the core (links close, state is saved; up to about 3 s). The object is unusable
    /// afterwards. Call it off the main thread before the last reference goes: dropping a
    /// running core stops it on the thread that drops it.
    pub fn stop(&self) {
        self.core.stop();
    }
}

/// An address as Network.framework prints it: `192.168.1.5`, `fe80::1%en0` (the scope is
/// dropped; the core puts in the interface it dials from).
fn parse_ip(s: &str) -> Option<IpAddr> {
    let s = s.split('%').next().unwrap_or(s);
    s.trim_matches(|c| c == '[' || c == ']').parse().ok()
}

fn failed(code: &str, message: &str) -> UcError {
    UcError::Failed {
        code: code.into(),
        message: message.into(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn opts(dir: &std::path::Path, tag: &str) -> StartOptions {
        StartOptions {
            state_dir: dir.display().to_string(),
            device_type: 4,
            name: "Test iPhone".into(),
            keychain_group: None,
            test: Some(TestOptions {
                profile: format!("m{}-{tag}", std::process::id() % 100_000),
                loopback: Some("127.0.0.1".into()),
            }),
        }
    }

    #[test]
    fn starts_answers_and_stops() {
        let tmp = tempfile::tempdir().unwrap();
        let c = UcCore::start(opts(tmp.path(), "a")).unwrap();
        let st: Value =
            serde_json::from_str(&c.call("status".into(), String::new()).unwrap()).unwrap();
        assert_eq!(st["state"], "not-set-up", "{st}");
        let devs: Value =
            serde_json::from_str(&c.call("devices.list".into(), "{}".into()).unwrap()).unwrap();
        assert_eq!(devs[0]["os"], "iPhone", "{devs}");
        // An error keeps its IPC code.
        match c.call("pair.join".into(), r#"{"code":"12"}"#.into()) {
            Err(UcError::Failed { code, .. }) => assert_eq!(code, "bad-code"),
            other => panic!("{other:?}"),
        }
        match c.call("status".into(), "not json".into()) {
            Err(UcError::Failed { code, .. }) => assert_eq!(code, "bad-params"),
            other => panic!("{other:?}"),
        }
        // A second start on the same folder is refused.
        match UcCore::start(opts(tmp.path(), "a")) {
            Err(UcError::Failed { code, .. }) => assert_eq!(code, "already-running"),
            Ok(_) => panic!("second start worked"),
        }
        c.stop();
        assert!(c.call("status".into(), String::new()).is_err());
    }

    #[test]
    fn device_type_is_checked() {
        let tmp = tempfile::tempdir().unwrap();
        let mut o = opts(tmp.path(), "b");
        o.device_type = 2;
        assert!(UcCore::start(o).is_err());
    }

    #[test]
    fn parses_network_framework_addresses() {
        assert_eq!(
            parse_ip("192.168.1.5"),
            Some("192.168.1.5".parse().unwrap())
        );
        assert_eq!(parse_ip("fe80::1%en0"), Some("fe80::1".parse().unwrap()));
        assert_eq!(parse_ip("[fd00::2]"), Some("fd00::2".parse().unwrap()));
        assert_eq!(parse_ip("not an ip"), None);
    }
}
