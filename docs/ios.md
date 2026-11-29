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
| UcKit | `apps/ios/UcKit` | Swift framework shared by the app and the extension: `RealCore` (calls off the main thread), models, `Bonjour` (NWBrowser, resolves with a UDP `NWConnection`), `SyncOnOpen`, `DemoCore` (scripted, for UI tests), theme and words. Links the Rust library once. |
| App | `apps/ios/App` | SwiftUI: first run (F1), code entry (E1), QR scanner (AVFoundation), How it works (W3), Home with the dark card, devices and settings (H3, T3, P1), sheets (E3), iPad split view. |
| Share Extension | `apps/ios/ShareExtension` | X1: text, link or image becomes the latest copy, then it closes. Runs the core only for that moment. |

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

## The app (PR 4)

- `apps/ios/project.yml` (XcodeGen; the `.xcodeproj` is not committed). Targets: `UcKit`,
  `UniversalClipboard`, `ShareExtension`, `AppTests`, `AppUITests`. Bundle IDs
  `com.universalclipboard.ios` and `.share`, App Group `group.com.universalclipboard`, Keychain
  group `$(AppIdentifierPrefix)com.universalclipboard.shared`. Version from `MARKETING_VERSION`
  (keep it equal to `Cargo.toml`).
- The core runs only while the app is in front (`scenePhase`), so the Share Extension can run
  it (one core per state folder).
- **On open** (`UcKit/Sync.swift`): if the pasteboard's change count moved since our last write
  or read (kept in the App Group), the user's copy is the newest: read it and share it. Else
  fetch the group's newest and write it `.localOnly`. While the app is open, a clip that
  arrives goes to the pasteboard at once.
- **iOS 27 refuses the automatic read** (found 2026-11-29 in the Simulator, iOS 27.2): reading
  another app's copy fails with `PBErrorDomain 13 "Operation not authorized"` and no prompt,
  unless Paste from Other Apps is Allow. The app then shows a card "You copied something new"
  with the system Paste button (`PasteButton`, `UIPasteControl`), which needs no permission.
  Not in the mockups; to check on a real iPhone (S5 part 2). The test runner cannot read the
  pasteboard either, so the live test checks the change count, not the text.
- Device logos are the mockups' SVG paths as vector PDFs in `Resources/Assets.xcassets`; the app
  icon is the Paper Layers tile full bleed (`Resources/AppIcon.svg`).

## Tests

- `cargo test -p uc-mobile`: start, calls, error codes, the lock, address parsing.
- `crates/uc-cli/tests/embedded.rs`: the embedded core with a desktop agent (code and QR
  pairing, copies both ways, an image, no computer on, the lock).
- `sh crates/uc-mobile/swift-smoke/run.sh` (macOS): a Swift program built with the generated
  bindings pairs with a desktop test agent on loopback and a copy moves both ways. Headless,
  fake clipboards, file keys. CI job `ios-core` runs it with the iOS clippy and the XCFramework
  build.
- `sh apps/ios/run-tests.sh` (macOS, headless, nothing on screen): unit tests (`SyncOnOpen`
  with a fake pasteboard and core), every screen with `DemoCore` on an iPhone 18 Pro and an
  iPad Pro 13-inch, light and dark, and the live test: the real core in the Simulator pairs by
  code with a desktop test agent on loopback, the Simulator's copy reaches the agent through the
  Paste button, and the agent's copy reaches the Simulator's pasteboard. Screenshots are in
  `apps/ios/build/screens/`.
- Not covered yet: the iOS Keychain store needs an app with the keychain-sharing entitlement,
  so it is tested in the Simulator with the app (PR 4). Without a group (unsigned Simulator
  builds) the same device-only store runs without `kSecAttrAccessGroup`; the core never falls
  back to `keyring` on iOS, whose items would move with a backup.
