# The agent and the uc CLI (M7): how the plan was read

Date: 2026-11-14. Crates: `uc-agent` (binary `uc-agent`), `uc-cli` (binary `uc`).
Plan: sections 2.2 to 2.7, 3.2, 3.8, 3.12, 4.1, 7 (M7). Protocol: 4, 5.7 to 5.9.

This page lists where the plan left room, and the choice M7 made.

## Shape

- One core task owns all state: the sync engine, the network (`uc-net`), the membership
  graph and pairing host (`uc-pair`), the key store (`uc-keys`) and the clipboard backend.
  It runs on the main thread of a 2-thread tokio runtime, so the macOS pasteboard (not
  `Send`) stays on one thread.
- Clipboard change events: Windows and Linux backends send them on a channel; macOS is polled
  with the M5 `Poller`. The core waits 150 ms (settle time) and then reads.
- Pairing stream I/O runs in its own tasks (`pairing.rs`). The inviter's state machine stays
  in the core, because it signs the `add` change on the graph.

## Files and where things live

| What | Where |
|---|---|
| State (`state.json`) | Windows `%LOCALAPPDATA%\UniversalClipboard[-profile]`, macOS `~/Library/Application Support/uclip[-profile]`, Linux `~/.local/share/uclip[-profile]` |
| Device key | key store entry `device-key` |
| Group secret | key store entries `group-secret` and `group-secret-prev` (4-byte epoch + 32 bytes) |
| Log | `agent.log` in the state folder, rotates at 256 KB to `agent.log.1`. Level: `UCLIP_LOG` (`trace`/`debug`/`info`/`warn`/`error`, any case; default `info`). At `info`: start (version, OS), link up/down and path changes (4-byte device ID prefix only), every skipped copy with its reason (own echoes stay at `debug`), parts not sent, panics, start failures, a dead clipboard watcher. The diagnostic report takes the last 100 lines across both files. Review 2026-11-15: `research/universal-clipboard/2026-11-15-copy-cases-and-network-review.md`. |
| IPC | Windows `\\.\pipe\uclip-<SID>[-profile]`; macOS `<state>/agent.sock`; Linux `$XDG_RUNTIME_DIR/uclip[-profile]/agent.sock` |
| Single agent | lock file `agent.lock` (held for the whole run) plus the first-instance pipe or the socket check. A second agent exits with code 3. |
| Received files (0.2.0) | Windows `%LOCALAPPDATA%\Temp\Universal Clipboard[-profile]`, macOS `~/Library/Caches/Universal Clipboard[-profile]`, Linux `$XDG_CACHE_HOME/Universal Clipboard[-profile]` (else `~/.cache`); test profiles `<state>/files`. One folder per copy (8-character ID), `.part` while it arrives. |

**Plan 3.12 says the group secret is in `state.json`, wrapped with a key from the key
store.** M7 keeps it in the key store itself. The result is the same or stronger (the secret
never touches `state.json`), and it needs no extra cipher.

## IPC (plan 3.2)

JSON lines: request `{"id","call","params"}`, reply `{"id","ok","result"|"error"}`, events
`{"event","data"}` after `subscribe`. Calls: the plan's list plus `setup.status`,
`setup.step`, `firewall.check` (looks at the Windows rule again; `uc firewall check|add`),
`version`, `quit` (0.3.0: the tray's Quit and `uc quit`; it sends the event `quitting`
first, so the tray icon ends too, and exits 0, so launchd and the Linux supervisor leave it
stopped; `uc quit` never starts an agent), `files.copy` and `transfer.stop` (file sync, below), and `update.status`, `update.apply`, `update.later` (`uc update [--install | now |
later]`; the agent checks once at start and never installs without the user, see
`docs/install.md` "Self-update"). Event `update` carries the `update.status` reply. Test profiles also accept `debug.copy`, `debug.copy_files`,
`debug.clipboard` (text, file paths, and the BLAKE3 of the PNG next to them), `debug.wake` and
`debug.shutdown`; the real app refuses them.

Hardening:
- Windows: `FILE_FLAG_FIRST_PIPE_INSTANCE`, DACL `D:P(A;;GA;;;<user SID>)`, remote clients
  refused. The agent checks each client process's SID; the client checks the server's SID
  before it sends anything. **Open (M9):** the check that the server is *our signed* agent
  needs code signing.
- Unix: socket `0600` in a `0700` folder; both sides check the peer UID (`SO_PEERCRED` /
  `getpeereid` through tokio).

## Sync connections (protocol 5.9)

- On every link the agent sends its own `Hello` first. `Hello` now carries the group ID (a new
  last field, `group`). After the peer's `Hello`: group check, removed check, then the agent
  sends `Membership` with the changes the peer lacks (`Graph::missing_for(peer heads)`). After
  the peer's `Membership`: insert, evaluate, and open the gate only if the peer is a member.
- Only then the engine gets the link (`Engine::connect` sends the engine's `Hello` and
  `Latest`), the network gets `ready` (addresses may flow), and `WantSecret` goes out if this
  device lacks the current secret.
- Before the gate opens, any other frame closes the link.
- **Probation (the admission hook M2 left open):** `uc-net` gives an unknown key one probation
  link at a time, for at most 10 s, with no addresses. The agent counts its frames and
  changes (64 KiB, 256 changes). After membership sync it either becomes a member (the link
  stays and becomes a normal link) or the agent ends the probation.
- **A removed key that connects** gets the whole graph and a `Removed` hint, then the link
  closes after 1 s. It reads nothing from that device. Without this, a device removed while
  it was off would never learn it (it would show "Asleep or away" for ever).
- `WantSecret` and `Secret` are new message types 7 and 8 on `uclip/1`. The agent routes
  them (and `Membership`, `AddrUpdate`) before the engine.

## Membership actions

- Remove: `sign_remove` (with the `rotate` and the new secret), spread to every open member
  **including the removed one**, then its link closes after 1 s so the frames get out.
- 5.7 "sync membership with every member (3 s) before signing a remove": **not done.** The
  open links already ran membership sync when they opened, so the past of the remove is
  current with every connected member. A member that is offline is the honest limit of 3.7.
- 5.8 rotation wait: 30 to 60 s (1 to 2 s with `UCLIP_TEST_FAST`).
- Self wipe (5.7): only from the agent's own evaluation. It wipes the group, makes a new
  device key and restarts the network with it. The status shows "Another device removed
  this one".
- `uc leave` (the window's "Remove this device and forget everything"): signs a remove of
  itself, spreads it, waits 1 s, wipes the group and the key, and turns start at login off.
  The Windows firewall rule offer is M9.

## Pairing

- `uc pair show`: makes the group if there is none, opens the pairing (`Host::open`),
  advertises `_uclip-pair._udp.local` (new in `uc-net`), prints the code as `418 207` and draws
  the QR code (`UCLIP1:...`) in the terminal, then waits for `pair.added`.
- `uc pair enter`: code mode only. Computers type the code (plan 2.3); the QR payload is taken
  only from an in-app scanner (protocol 4.3), so the CLI does not take it. The joiner dials
  every inviter it finds with the new `Net::dial_pair_any` (any server key: the PAKE proves who
  answered), at most 8 at a time, 32 in total, 20 s. A wrong code is reported 2 s after the
  last inviter answered.
- "Leave your other devices and join these?": the CLI asks; `--yes` answers yes.
- Test profiles on loopback: `uc-pair`'s LAN rule has no loopback switch, so the agent shows a
  loopback pairing connection to it as one private on-link address. `uc-net` already applied
  its own rule with the loopback test policy. Only test profiles with `UCLIP_TEST_LOOPBACK`.

## Settings

Keys (`uc settings set <key> <value>`): `start-at-login`, `tray-icon` (0.3.0, on: the agent
starts the window binary with `--tray` at its start and when it is turned on; test profiles
append `tray` to `<state>/update/window-opens.log` instead), `sync-images`, `image-limit-mb`
(1 to 25, the plan's "image size cap"), `keep-formatting`, `forward-apple-clips` (macOS
only), `device-name` (a `rename` change when in a group).

- `keep-formatting` is stored; HTML writing is M11, so it changes nothing yet.
- **Decision 8 (forward Apple Handoff clips) is still open.** Default **off**, the safer
  choice: the macOS backend does not even read the content of such a clip
  (`set_read_remote_content(false)`), and the engine skips it (`SkipReason::Remote`). The
  setting turns both on.

## File copies (0.2.0, 2026-11-16)

Spec: `docs/plan/2026-11-16-file-sync.md` section 5. Code: `src/files.rs` (walk, hash, send,
receive, files folder), `src/agent/transfers.rs` (jobs, notes, `transfer` view).

- **Off the main loop.** The walk and hashing run in `spawn_blocking` (BLAKE3, mmap and
  multithreaded from 16 MiB); sends and receives are tokio tasks. The core only sees their
  results, by generation or serial number, so a stale one is dropped.
- **Settings:** `auto-file-copy` ("Copy smaller files automatically", `on`/`off`, default on;
  renamed from `sync-files` 2026-11-17, old `state.json` loads through a serde alias) and
  `file-limit-mb` (1 to 10,240, default 100: the largest automatic file copy, checked on the
  copying device only). Off only skips Ctrl+C / Cmd+C file copies on this device (note
  "Automatic file copies are off. Use Copy files... in the app."); `files.copy` / `uc copy`,
  receiving and running transfers are not affected.
- **Copy action:** IPC `files.copy { paths, picked: true }` and `uc copy <path>...` (paths made
  absolute by the CLI; a missing path fails at once). It makes the items the latest copy, like
  Ctrl+C, so the "no send or get" rule holds. The agent puts the picked items on its own
  clipboard with our marker, so the watcher never treats them as a new automatic copy.
- **Stop:** `transfer.stop` and `uc transfer stop` end the walk, the fetch and every send. The
  other side shows "<device> stopped sending the files." or "Stopped.". A sender that could not
  open the stream (no data link, copy gone, stream refused) sends `FilesCancel` code 3 (failed),
  and the receiver shows "<device> could not send the files. Copy them again.". A data stream
  whose head breaks, times out or is bad is reported to the engine as a failed fetch (asked
  again under the retry rules), unless it was reset as superseded (an older copy's). A newer copy of anything
  cancels too ("A newer copy replaced these files.", also when the sender's `FilesCancel`
  arrives before the newer copy).
- **Status:** `uc status --json` has `transfer` (`{id, phase: preparing|sending|receiving,
  device, done, total, files}` or null) and `last_transfer_error`. The window gets the same as
  the `transfer` event, at most 4 per second.
- **Files folder:** each receive attempt has its own `<short id>-<attempt>.part` and final
  `<short id>-<attempt>` folder (an existing name from an earlier run gets ` (2)`), so a late,
  cancelled attempt never replaces or deletes a newer one. The last 3 received copies are kept,
  and never a folder that is current, pending or a send source. At start, `.part` leftovers and
  folders older than 7 days go. On Windows the final rename retries for up to 2 s (Defender, the
  indexer).
- **Marked as from another computer** (Max, 2026-11-16): before the rename, every received file
  gets the NTFS stream `Zone.Identifier` = `[ZoneTransfer]
ZoneId=3
` on Windows, and
  every received file and folder gets `com.apple.quarantine` = `0083;<hex unix time>;Universal
  Clipboard;` on macOS (`setxattr`). Best effort: a volume without streams or attributes is
  logged at debug and the copy goes on. Linux: nothing (the exec bit stays as sent).
- **Activity and logs:** counts and sizes only ("3 files, 12 MB"), never a file or folder name.
- **Test switches:** `UCLIP_TEST_SEND_RATE=<bytes/s>` slows sends so a test can act during
  one; `UCLIP_TEST_NO_FILES=1` sends no feature bits (a 0.1.x peer);
  `UCLIP_TEST_SERVE_REFUSED=1` makes every file send fail before its stream opens (the
  receiver must get a `FilesCancel`). `UCLIP_TEST_LOOPBACK` may
  also be a LAN address (`10.77.0.n` in the network lab), which counts as a physical /24.

## Embedded core (iPhone and iPad, 2026-11-29)

Plan: `docs/plan/2026-11-28-ios-ipad.md` (section 2, note of 2026-11-29). Spike: `docs/spikes/s5-ios.md`.

- `uc_agent::embed::Embedded::start(profile, Embed { device_type, name })` runs the same `Core`
  on its own thread inside the app. `call(name, params)` takes the IPC JSON and blocks until the
  reply. `try_event()` gives events after `subscribe`. There is no socket: an app container path
  is too long for a Unix socket (104 bytes).
- `Profile::embedded(dir)`: the real app (no test switches) with its state folder in the App
  Group container. Tests use `Profile::test` and set switches in `Profile::test_vars`
  (loopback, fast timers, file key store), because a test runs the core in its own process.
- What changes with `Embed`: role `PullOnly` in the engine and in the gate `Hello`; device type
  4 or 5 in pairing, the group and `devices.list`; the OS name until the user renames; feature
  bits 0, so peers send no file copies; a memory clipboard (`Backend::Fake`); no start at login,
  tray, or self-update.
- Calls only an embedded core answers (`ipc::EMBED_CALLS`; desktops refuse them):
  - `clip.set {text?, png? (base64)}`: the app read the pasteboard. It becomes the latest copy at
    once (no settle time). The reply has `sent_to`, `no_member_online` and `skipped`.
    **The app decides what is new**: the core has no memory of the pasteboard across a cold
    start (iOS ends apps often), so it stamps every `clip.set` as a new copy. The app calls it
    only when `UIPasteboard.changeCount` differs from the count after its own last write (kept
    on disk). Else a cold open would send an old clip back to the group as the newest.
  - `clip.get`: what the core holds for the pasteboard (`seq`, `text`, `png`). `seq` rises with
    each write, so the app writes each clip once.
  - `sync.fetch`: the app opened. `outcome` is `applied`, `requested` (it arrives soon, see
    `clip.get`), `already-current`, `nothing-held` or `no-member-online`.
- `pair.join {qr}`: QR mode (protocol 4.3) for the in-app scanner. The joiner checks the TLS
  key against the QR's key and dials the QR's addresses under the LAN rule. Desktops (and the
  CLI) accept only the code.
- One core per state folder (`agent.lock`): if the app runs it, the Share Extension's start
  fails with "already running" (PR 5 decides what the extension does then).
- Tests: `crates/uc-cli/tests/embedded.rs` (code and QR pairing with a desktop agent, copies both
  ways, an image, "no computer is on", the lock).

## OS hooks

| | Windows | macOS | Linux |
|---|---|---|---|
| Start at login | `HKCU\...\Run` value `UniversalClipboard`. Store build: startup task (M9, spike S8). | LaunchAgent plist `io.github.maxaubert.uclip.agent` in `~/Library/LaunchAgents` (`KeepAlive` on crash). `SMAppService` needs the app bundle: M9. | XDG autostart with `uc-agent --supervise` |
| Test profiles | sandbox key `HKCU\Software\UniversalClipboard-test\<profile>\Run` | `<state>/autostart/LaunchAgents` | `<state>/autostart` |
| Sleep and wake | `PowerRegisterSuspendResumeNotification`, plus the time-jump check | time-jump check (a 1 s tick that comes more than 5 s late, or a wall clock jump) | same as macOS |
| Crash restart | none yet (M9 decides with the installer) | `KeepAlive` | `--supervise`: 1 s doubling to 60 s, reset after 60 s up; stops on exit 0 or 3 |

- **Windows firewall (decision 2026-11-14, Max):** no setup row, and the network never waits.
  The NSIS installer adds the rule (`docs/install.md`). At each network start the agent checks
  it: there, it accepts incoming; missing, outbound-only (`NetConfig::accept_incoming = false`)
  and a non-blocking `note` in `status` with the fix `uc firewall add`. "Needs attention"
  (`fix_code` `firewall`) only when in a group with nobody connected. Old `state.json` files
  with the `firewall` field still load (ignored). Whether Windows shows its own alert for our
  UDP sockets in outbound-only mode is checked on `win-b`.
- **Start at login (decision 2026-11-14, Max):** on by default, not a setup row. The first run
  turns it on once (`state.json` `autostart_default_done`); a later "off" from the settings or
  `uc settings set start-at-login off` is never undone. Setups from before the decision keep
  their answer. Test profiles do this in their sandbox.
- **Setup rows left:** none of their own on any OS. macOS shows "local-network" only when the
  network failed (Allow retries it) and "paste" only when paste access is not "allow" (macOS
  lets the launchd agent do both without a prompt, checked 2026-11-14 on macOS 27.2); "desktop"
  when a Linux desktop blocks the clipboard. Otherwise `uc setup` only marks setup as done.
- **macOS paste access (plan 3.9):** the agent reads `accessBehavior`; "Ask" or "Deny" gives
  "Needs attention". The "detect first" step uses the pasteboard **type list**, which reads no
  content and shows no prompt (M5 checked this); the `detect*` pattern methods add nothing for
  us, because we sync every text, not patterns. `uc setup` makes the one read on purpose
  (row "Read what you copy"). Proving that this is silent on the general pasteboard is spike
  S2 with Max at the Mac.
- **Port in use:** `uc-net` moves to a new port and the agent stores it; peers learn it by
  gossip.

## Test switches

Only test profiles (any `UCLIP_PROFILE` that is not empty) read these; see `profile.rs`.
`UCLIP_STATE_DIR`, `UCLIP_TEST_KEYSTORE=file`, `UCLIP_TEST_CLIPBOARD=os`,
`UCLIP_TEST_PASTEBOARD`, `UCLIP_TEST_LOOPBACK`, `UCLIP_TEST_PAIR_ADDRS` (read by `uc`),
`UCLIP_TEST_FAST`, `UCLIP_TEST_SEND_RATE`, `UCLIP_TEST_NO_FILES`, `UCLIP_TEST_SERVE_REFUSED`, `UCLIP_TEST_FIREWALL_RULE` (`present` or `absent`: fakes the Windows rule
check; without it a test profile needs no rule), `UCLIP_TEST_NO_LAN=1` (only a Hyper-V internal
switch, no socket: the "no network it can use" path). **A test profile never opens the user's clipboard:** the OS backend only
inside `tools/winhost` (Windows), on a named pasteboard (macOS), or on a display the test
started (Linux, Docker). Elsewhere it refuses, and two tests check that.

## Tests

| Test | Where it ran (2026-11-14) |
|---|---|
| `uc-cli` unit: every settings-window action maps to a `uc` command; every IPC call is reachable; `--json` everywhere; no send/get | PC, Mac, WSL |
| `agents.rs`: 3 agents paired through the CLI (third from the second device), copy matrix, rename, pause and resume, settings, remove (the removed device learns it), leave, no content in logs or report; restart and reconnect, newest clip after reconnect, single agent; wrong code; start at login on by default in the sandbox and kept off after a restart; a missing firewall rule is a note, not a setup step | PC, Mac, WSL |
| `agents.rs`, file sync (2026-11-16): `uc copy` of a folder and a file; an automatic folder tree with nested files, an empty folder, the exec bit (macOS, Linux) and a zip; the over-limit note; `uc copy` of a 300 MB file; a newer copy on either side cancels; `uc transfer stop` on either side; keep-3; `auto-file-copy` off on the receiver (still receives, its Ctrl+C of a file gets the note and is not sent, its `uc copy` is sent); the single-image companion (and none with Sync images off); a 0.1.x peer (`UCLIP_TEST_NO_FILES`) stays connected and the sender says it needs an update; no file names in logs. Review fixes (2026-11-16): removing a receiver whose send runs starts the queued send (4 agents); a send that cannot open its stream (`UCLIP_TEST_SERVE_REFUSED`) tells the receiver; keep-3 never deletes a received folder copied again (a send source); `files.copy` with a missing path fails in the walk with a note | PC |
| `netns_files.rs` (network lab rows 11 and 12): 200 MiB over lossy Wi-Fi; receiver asleep 40 s mid-transfer, asked again after wake | WSL (`tools/netsim/run-wsl.sh`) |
| `winhost.rs`: one agent on the real Windows clipboard in a private window station, paired with a fake-clipboard agent, copy matrix both ways | PC |
| `macpb.rs`: one agent on the real macOS backend with a named pasteboard, copy matrix | Mac over ssh, no prompt, nothing on screen |
| `linux_live.rs`: an X11 agent (Xvfb) and a Wayland agent (headless Sway), copy matrix | Docker (`live/docker.sh`), CI `linux-clipboard` |
| `supervise.rs`: kill -9 the agent, the supervisor starts it again; a clean exit ends it | Mac, WSL |
| guard tests: a test profile refuses the user clipboard outside winhost / without a named pasteboard | PC, Mac |
| `uc-net` loopback: probation link, removed keys, promotion to member | PC, Mac, WSL |

## Idle use (plan M7 target: under 0.5% CPU, under 40 MB)

Two release agents, paired and connected on loopback, measured for 120 s after 10 s of rest.

| OS | CPU (of one core) | Memory |
|---|---|---|
| Windows 11 (PC, fake clipboard) | 0.026% and 0.039% | working set 15.2 MB and 12.4 MB |
| macOS 27.2 (Mac mini; agent A on the real backend, named pasteboard, polling) | 0.067% (A) and 0.033% | RSS 12.4 MB and 10.9 MB |
| Linux (WSL Ubuntu, fake clipboard) | 0.05% and 0.06% | RSS 8.8 MB and 8.9 MB |

## Not done here (open)

- **Cross-OS runner (plan 6.5):** `tools/e2e/cross-os.ps1` is written down to the host check
  and stops with "PENDING" until the lab VMs exist (decision 9, M0a). The reboot checks in
  `win-b`, `mac-b` and the Linux VMs wait for the same.
- **Two users on one computer:** the design gives each user an own pipe (SID in the name),
  socket, state folder and port, but it was not run with a second user account.
- `SMAppService`, the Store startup task and the firewall rule helper: done in M9
  (`docs/install.md`). The signed-server check on the Windows pipe still needs code signing.
- The Opus security review with a fresh context covers M3 and M7 together (plan M10).
