# iPhone and iPad: how it is built

Plan: `docs/plan/2026-11-28-ios-ipad.md`. Spike: `docs/spikes/s5-ios.md`. The core's calls:
`docs/agent.md`, "Embedded core".

## Layers

| Layer | Where | What |
|---|---|---|
| Agent core | `crates/uc-agent` (`embed.rs`, `Embed` in `agent.rs`) | The desktop core in embedded mode: pull-only, device type 4 or 5, memory clipboard, calls through a channel. |
| Bindings | `crates/uc-mobile` | UniFFI (proc macros). One object, `UcCore`: `start(StartOptions)`, `call(method, paramsJson)`, `nextEvent()`, `bonjourFound(...)`, `stop()`. JSON in and out, the same as the desktop IPC. |
| Discovery | `uc_net::BridgeDiscovery` | The app browses `_uclip._udp` and `_uclip-pair._udp` with `NWBrowser` and calls `bonjourFound`. `mdns-sd` sends raw multicast, which needs Apple's restricted multicast entitlement on a device; `NWBrowser` does not. The phone never advertises. |
| Keys | `uc_keys::open_group_store` (iOS only) | Keychain items in the access group of the app and the Share Extension, `AfterFirstUnlockThisDeviceOnly`, not synchronizable (no iCloud, no move to a new phone through a backup). |
| App | `apps/ios` (PR 4) | SwiftUI app and Share Extension. |

## Build

- `sh apps/ios/build-rust.sh [debug|release]` builds the static library of `uc-mobile` for
  `aarch64-apple-ios` and `aarch64-apple-ios-sim` (shared `CARGO_TARGET_DIR`), generates
  `apps/ios/Generated/uc_mobile.swift` and makes `apps/ios/UcMobile.xcframework`. Both are
  git-ignored. A release build takes about 40 s on the Mac mini; the XCFramework is about 90 MB
  (static, before the app's linker strips it).
- The staticlib crate type is added only here (`cargo rustc --crate-type staticlib`), so
  workspace builds on Windows and Linux do not make it.
- Deployment target 18.0 for Rust and for the C parts (`CFLAGS_aarch64_apple_ios*`), else the
  linker warns that objects were built for 27.2 (spike S5).
- Link flags the app needs (spike S5): `-lc++ -lresolv -framework Network -framework Security
  -framework SystemConfiguration`.
- The bindgen binary is behind the `bindgen` feature: `cargo run -p uc-mobile --features
  bindgen --bin uniffi-bindgen`.

## Tests

- `cargo test -p uc-mobile`: start, calls, error codes, the lock, address parsing.
- `crates/uc-cli/tests/embedded.rs`: the embedded core with a desktop agent (code and QR
  pairing, copies both ways, an image, no computer on, the lock).
- `sh crates/uc-mobile/swift-smoke/run.sh` (macOS): a Swift program built with the generated
  bindings pairs with a desktop test agent on loopback and a copy moves both ways. Headless,
  fake clipboards, file keys. CI job `ios-core` runs it with the iOS clippy and the XCFramework
  build.
- Not covered yet: the iOS Keychain store needs an app with the keychain-sharing entitlement,
  so it is tested in the Simulator with the app (PR 4). Without a group (unsigned Simulator
  builds) the same device-only store runs without `kSecAttrAccessGroup`; the core never falls
  back to `keyring` on iOS, whose items would move with a backup.
