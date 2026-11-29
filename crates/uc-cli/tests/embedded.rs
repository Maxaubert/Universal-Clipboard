//! The embedded core (iPhone and iPad mode, `docs/plan/2026-11-28-ios-ipad.md`) against a
//! real desktop agent on loopback: pairing by code and by QR payload, a copy each way, the
//! "no computer is on" state, and one core per state folder. Fake clipboards only.

mod common;

use std::io::{BufRead, BufReader};
use std::process::{Child, Stdio};
use std::time::{Duration, Instant};

use common::Agent;
use serde_json::{Value, json};
use uc_agent::agent::Embed;
use uc_agent::embed::Embedded;
use uc_agent::profile::Profile;

struct Phone {
    core: Embedded,
    profile: Profile,
    _tmp: tempfile::TempDir,
}

fn phone(tag: &str) -> Phone {
    let tmp = tempfile::Builder::new().prefix("ucp").tempdir().unwrap();
    let name = format!("p{}-{tag}", std::process::id() % 100_000);
    let mut profile = Profile::test(&name, tmp.path().to_path_buf()).unwrap();
    for (k, v) in [
        ("UCLIP_TEST_LOOPBACK", common::ip(9)),
        ("UCLIP_TEST_FAST", "1".to_string()),
        ("UCLIP_TEST_KEYSTORE", "file".to_string()),
    ] {
        profile.test_vars.insert(k.into(), v);
    }
    let core = Embedded::start(
        profile.clone(),
        Embed {
            device_type: 4,
            name: "Test iPhone".into(),
        },
    )
    .expect("embedded core starts");
    Phone {
        core,
        profile,
        _tmp: tmp,
    }
}

/// `uc pair show --json` on the desktop: the first line (code, QR, port) and the running CLI.
fn show(desk: &Agent) -> (Value, Child, BufReader<std::process::ChildStdout>) {
    let mut c = desk
        .command(env!("CARGO_BIN_EXE_uc"))
        .args(["pair", "show", "--json"])
        .envs(desk.env())
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    let mut out = BufReader::new(c.stdout.take().unwrap());
    let mut line = String::new();
    out.read_line(&mut line).unwrap();
    (serde_json::from_str(line.trim()).unwrap(), c, out)
}

fn wait_until(what: &str, secs: u64, mut f: impl FnMut() -> bool) {
    let t = Instant::now();
    while t.elapsed() < Duration::from_secs(secs) {
        if f() {
            return;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    panic!("timed out: {what}");
}

fn connected(p: &Phone) -> bool {
    p.core
        .call("devices.list", json!({}))
        .ok()
        .and_then(|v| v.as_array().cloned())
        .is_some_and(|a| a.iter().any(|d| d["state"] == "Connected"))
}

fn pair_by_code(desk: &Agent, p: &Phone) {
    let (v, mut c, _out) = show(desk);
    let code = v["code"].as_str().unwrap().replace(' ', "");
    let port = v["port"].as_u64().unwrap();
    let r = p.core.call(
        "pair.join",
        json!({"code": code, "test_addrs": format!("{}:{port}", desk.ip)}),
    );
    assert!(r.is_ok(), "pair.join: {r:?}\ndesktop log:\n{}", desk.log());
    let _ = c.kill();
    let _ = c.wait();
}

#[test]
fn phone_pairs_by_code_and_copies_both_ways() {
    let mut desk = Agent::new(1);
    desk.start();
    let p = phone("code");
    pair_by_code(&desk, &p);
    wait_until("phone link", 15, || connected(&p));

    // The desktop sees an iPhone.
    let devs = desk.call("devices.list", json!({}));
    let phone_row = devs
        .as_array()
        .unwrap()
        .iter()
        .find(|d| d["this"] == false)
        .cloned()
        .unwrap();
    assert_eq!(phone_row["os"], "iPhone", "{devs}");
    assert_eq!(phone_row["name"], "Test iPhone");

    // Phone to desktop: the app hands over what it read from the pasteboard.
    let r = p
        .core
        .call("clip.set", json!({"text": "from the phone"}))
        .unwrap();
    assert_eq!(r["no_member_online"], false, "{r}");
    wait_until("desktop has the phone's copy", 15, || {
        desk.clipboard().as_deref() == Some("from the phone")
    });

    // Desktop to phone: the app opens and fetches.
    desk.copy("from the desktop");
    let before = p.core.call("clip.get", json!({})).unwrap()["seq"]
        .as_u64()
        .unwrap();
    wait_until("phone has the desktop's copy", 15, || {
        let _ = p.core.call("sync.fetch", json!({}));
        let g = p.core.call("clip.get", json!({})).unwrap();
        g["text"] == "from the desktop" && g["seq"].as_u64().unwrap() > before
    });

    // An image the phone copied reaches the desktop as an image.
    let png = data_encoding::BASE64.encode(PNG_1X1);
    let r = p.core.call("clip.set", json!({"png": png})).unwrap();
    assert!(r["skipped"].is_null(), "{r}");
    wait_until("desktop has the phone's image", 15, || {
        desk.call("debug.clipboard", json!({}))["png"].is_string()
    });

    // Desktop-only settings are refused on the phone.
    let e = p.core.call(
        "settings.set",
        json!({"key": "start-at-login", "value": "on"}),
    );
    assert_eq!(e.unwrap_err().code, "not-here");
    // Subscribing twice gives each event once.
    p.core.call("subscribe", json!({})).unwrap();
    p.core.call("subscribe", json!({})).unwrap();
    while p.core.try_event().is_some() {}
    p.core
        .call(
            "settings.set",
            json!({"key": "device-name", "value": "Renamed iPhone"}),
        )
        .unwrap();
    std::thread::sleep(Duration::from_millis(300));
    let mut names = Vec::new();
    while let Some(ev) = p.core.try_event() {
        names.push(ev.event);
    }
    assert!(!names.is_empty(), "no event after a rename");
    let mut dedup = names.clone();
    dedup.dedup();
    assert_eq!(names, dedup, "an event came twice: {names:?}");

    // The embedded calls are refused on the desktop.
    let e = desk.try_call("clip.get", json!({}));
    assert!(e.is_err(), "desktop must refuse embedded calls: {e:?}");
    drop(p);
    desk.stop();
}

#[test]
fn phone_pairs_by_qr() {
    let mut desk = Agent::new(1);
    desk.start();
    let p = phone("qr");
    let (v, mut c, mut out) = show(&desk);
    let qr = v["qr"].as_str().unwrap().to_string();
    assert!(qr.starts_with("UCLIP1:"));
    let r = p.core.call("pair.join", json!({"qr": qr}));
    assert!(
        r.is_ok(),
        "pair.join qr: {r:?}\ndesktop log:\n{}",
        desk.log()
    );
    let mut added = String::new();
    out.read_line(&mut added).unwrap();
    assert!(added.contains("pair.added"), "desktop saw: {added}");
    let _ = c.kill();
    let _ = c.wait();
    wait_until("phone link", 15, || connected(&p));
    // A QR text from elsewhere is refused with a plain message.
    let e = p.core.call("pair.join", json!({"qr": "UCLIP1:NOTVALID"}));
    assert_eq!(e.unwrap_err().code, "bad-qr");
    drop(p);
    desk.stop();
}

#[test]
fn phone_says_no_computer_is_on() {
    let mut desk = Agent::new(1);
    desk.start();
    let p = phone("off");
    pair_by_code(&desk, &p);
    wait_until("phone link", 15, || connected(&p));
    desk.stop();
    wait_until("link down", 40, || !connected(&p));
    let r = p
        .core
        .call("clip.set", json!({"text": "nobody home"}))
        .unwrap();
    assert_eq!(r["no_member_online"], true, "{r}");
    let f = p.core.call("sync.fetch", json!({})).unwrap();
    assert_eq!(f["outcome"], "no-member-online", "{f}");
}

#[test]
fn one_core_per_state_folder() {
    let p = phone("lock");
    let second = Embedded::start(
        p.profile.clone(),
        Embed {
            device_type: 5,
            name: "Test iPad".into(),
        },
    );
    assert_eq!(
        second.err().map(|e| e.0).as_deref(),
        Some("already running")
    );
    // The first one still answers.
    assert!(p.core.call("status", json!({})).is_ok());
}

/// A valid 1 x 1 RGBA PNG.
const PNG_1X1: &[u8] = &[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x38, 0x11, 0xA0, 0xF1,
    0x1F, 0x00, 0x05, 0x64, 0x02, 0x40, 0x64, 0x52, 0x9C, 0x3A, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
    0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];
