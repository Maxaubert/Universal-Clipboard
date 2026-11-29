#!/bin/sh
# Swift smoke test of the uc-mobile bindings (macOS only, headless): a desktop test agent
# on loopback pairs with a Swift program that uses the generated bindings, and a copy moves
# both ways. Fake clipboards and file keys only.
# The work folder stays in $TMPDIR (macOS clears it); the script deletes nothing.
set -eu
cd "$(dirname "$0")/../../.."
ROOT=$(pwd)
export PATH="$HOME/.cargo/bin:$PATH"
T="${CARGO_TARGET_DIR:-$ROOT/target}"
# Short: the agent's Unix socket path must stay under 104 bytes.
W=$(mktemp -d "${TMPDIR:-/tmp}/ucsw.XXXX")
AG=""
PS=""
stop() {
  for p in $AG $PS; do kill "$p" 2>/dev/null || true; done
}
trap stop EXIT
cargo build -q -p uc-agent -p uc-cli
cargo rustc -q -p uc-mobile --lib --crate-type staticlib
cargo run -q -p uc-mobile --features bindgen --bin uniffi-bindgen -- generate \
  --library "$T/debug/libuc_mobile.a" --language swift --out-dir "$W/gen"
swiftc -O -module-name smoke -import-objc-header "$W/gen/uc_mobileFFI.h" \
  "$W/gen/uc_mobile.swift" crates/uc-mobile/swift-smoke/main.swift \
  -L "$T/debug" -luc_mobile -framework Security -framework SystemConfiguration \
  -framework CoreFoundation -o "$W/smoke"
mkdir -p "$W/m" "$W/p"
export UCLIP_PROFILE=swm UCLIP_STATE_DIR="$W/m" UCLIP_TEST_KEYSTORE=file \
  UCLIP_TEST_LOOPBACK=127.0.0.1 UCLIP_TEST_FAST=1 UCLIP_NO_START=1
"$T/debug/uc-agent" </dev/null >/dev/null 2>&1 &
AG=$!
for i in $(seq 1 50); do [ -S "$W/m/agent.sock" ] && break; sleep 0.1; done
"$T/debug/uc" pair show --json > "$W/pair.json" 2>/dev/null &
PS=$!
for i in $(seq 1 50); do [ -s "$W/pair.json" ] && break; sleep 0.1; done
CODE=$(head -1 "$W/pair.json" | python3 -c 'import json,sys;print(json.load(sys.stdin)["code"].replace(" ",""))')
PORT=$(head -1 "$W/pair.json" | python3 -c 'import json,sys;print(json.load(sys.stdin)["port"])')
"$W/smoke" "$W/p" "$CODE" "$PORT" > "$W/out.txt" 2>&1 &
SW=$!
# Wait for the Swift copy on the desktop, then copy back.
IPC="python3 crates/uc-mobile/swift-smoke/ipc.py $W/m/agent.sock"
for i in $(seq 1 300); do
  $IPC debug.clipboard | grep -q '"from swift"' && break; sleep 0.1
done
$IPC debug.copy '{"text":"from the mac"}' >/dev/null || true
RC=0
wait "$SW" || RC=$?
cat "$W/out.txt"
exit "$RC"
