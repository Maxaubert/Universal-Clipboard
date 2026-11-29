# Universal Clipboard

Clipboard sync between Windows, macOS, Linux, iOS and Android. Rust workspace in `crates/`.
Plan and spec: `docs/plan/2026-11-13-spec-and-plan.md` (read sections 5 to 7 first).
Desktop design (locked): `docs/design/desktop`. iPhone mockups (options, 2026-11-15): `docs/design/ios`. Desktop window (M8b): `docs/desktop.md`.
Core library choices (M1): `docs/core.md`.
Networking choices (M2, plain QUIC, LAN only): `docs/net.md`. Spike S1 so far: `docs/spikes/s1-interfaces.md`. Spike S5 (iOS, Simulator part): `docs/spikes/s5-ios.md`.
Windows clipboard backend and `tools/winhost` (M4): `docs/windows.md`.
Linux clipboard backends (M6), live tests in Docker: `docs/linux.md`.
Pairing and membership protocol (signed off, M3 implements it word for word): `docs/protocol.md`.
Pairing, membership and key store code notes (M3): `docs/pairing.md`.
macOS clipboard backend (M5): `docs/clip-mac.md`.
Agent, IPC and the `uc` CLI (M7), test switches, measurements: `docs/agent.md`.
Installers, firewall helper, self-update, keys and releases (M9): `docs/install.md`.
iPhone and iPad app (S5, M12, M14), approved 2026-11-28: `docs/plan/2026-11-28-ios-ipad.md`. Build and layers: `docs/ios.md`.
File and folder sync (0.2.0): spec `docs/plan/2026-11-16-file-sync.md`, agent part `docs/agent.md` "File copies".

## Rules
- Code goes on a branch and a PR. Never push code to main. `docs/*.md` may go to main.
- Tests run headless. Never touch the real clipboard; use the fake clipboard and `UCLIP_PROFILE=dev`.
- Rust copies and worktrees share ONE `CARGO_TARGET_DIR`.
- No "send" or "get" actions in the UI or CLI: the latest copy is on every device automatically. Copy files... and `uc copy` are copies (they make the items the latest copy, like Ctrl+C), not sends.
- The `uc` CLI is a full user interface: every settings-window action must also work from `uc` (plan 3.2).

## Build, test, release
- Typecheck/lint: `cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings`
- Unit: `cargo nextest run --workspace --no-tests=pass` (or `cargo test --workspace`)
- Network lab (plan 6.3, Linux root, WSL): `wsl -d Ubuntu -u root -- bash tools/netsim/run-wsl.sh`
- Real Windows clipboard tests: `crates/uc-clip-win/tests/real.rs`, run by nextest inside a private window station (winhost).
- E2E (headless): multi-agent tests `cargo nextest run -p uc-cli` (real agents on loopback, paired through `uc`; one in winhost on Windows; `tests/update.rs` = N, broken N+1, rollback). Linux live agents: `sh crates/uc-clip-linux/live/docker.sh`. Lab VMs `lin-gnome`, `lin-kde` (Hyper-V, `X:\uc-lab`, `tools/lab/README.md`; off when idle, checkpoint `clean`). Cross-OS runner `tools/e2e/cross-os.ps1`: later steps not written yet. Run when: apps/desktop/**, crates/uc-agent/**, crates/uc-cli/**
- iPhone and iPad: `sh apps/ios/run-tests.sh` (headless Simulator: unit, screens on iPhone and iPad, live pairing with a test agent). Rust part: `sh apps/ios/build-rust.sh`, `sh crates/uc-mobile/swift-smoke/run.sh`.
- Desktop UI: in `apps/desktop`: `npm ci && npm run check && npm test && npm run e2e` (headless; screenshots compared with the design, 1%). Shell: `cd apps/desktop/src-tauri && cargo test` and `npx tauri build --no-bundle` (never run it on screen). The shell is not in the root workspace.
- Build / package: `cargo build --release -p uc-agent -p uc-cli`, plus the window (`cd apps/desktop && npm ci && npx tauri build --no-bundle`, copy `src-tauri/target/release/universal-clipboard[.exe]` into the bin folder as `Universal Clipboard.exe` on Windows; CI does this in `package.yml`), then `pwsh packaging/windows/build.ps1 -Version X -Bin <target>/release -Out dist` (NSIS + MSIX), `sh packaging/macos/build-app.sh X <bin> dist` (on the Mac: `SKIP_DMG=1`), `wsl -d Ubuntu -- sh packaging/linux/wsl-build.sh X` (.deb, built `--no-default-features`)   Artifact: `dist/` (`*-setup.exe`, `*.msix`, `*.dmg`, `*.app.tar.gz`, `*.deb`)
- Install tests: CI (`package.yml`: `packaging/windows/test-install.ps1`, DMG mount check) and Docker for the .deb (`packaging/linux/test-deb.sh`). Install on Max's PC only as the install-before-merge step.
- Known failures to tolerate: none
- Version source: `Cargo.toml` (`workspace.package.version`)   Release: push a tag `vX.Y.Z` (must match Cargo.toml): `release.yml` builds, waits for approval in environment `release`, signs `latest.json` at 10%, makes a DRAFT release. `rollout.yml` raises the rollout.
- Install locally before merge: build NSIS with the window (`Universal Clipboard.exe` from `apps/desktop` in -Bin), run `<setup.exe> /S`   Confirm version: `uc --version`, `uc status --json` (`version`)
- Deploy: none
- Signing: Windows exe unsigned. macOS: ad-hoc in PR CI and local builds; releases are Developer ID signed and notarized by the `macos-signed` job in `release.yml` (secrets `MACOS_CERT_P12`, `MACOS_CERT_PASSWORD`, `APPLE_API_KEY_P8`, `APPLE_API_KEY_ID`, `APPLE_API_ISSUER_ID` in environment `release`; setup in `docs/install.md`). Update manifests: minisign-format updater key, secret outside the repo (`~/.config/uclip-release/updater.key`, and the `release` environment secret `UCLIP_UPDATER_KEY`).
