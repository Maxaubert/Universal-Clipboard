#!/bin/sh
# iPhone and iPad app tests, headless (Simulator.app is never opened, nothing on screen):
# unit tests, every screen with the scripted core on an iPhone and an iPad, and the live test
# (real core in the Simulator, paired with a desktop test agent on this Mac over loopback).
# Screenshots go to apps/ios/build/screens/<run>.XXXX/. Usage: sh apps/ios/run-tests.sh
# LIVE_ONLY=1: only the live test. PAD_ONLY=1: skip the iPhone run.
set -eu
cd "$(dirname "$0")"
IOS=$(pwd)
ROOT=$(cd ../.. && pwd)
export PATH="$HOME/.cargo/bin:$PATH"
T="${CARGO_TARGET_DIR:-$ROOT/target}"
PHONE="${PHONE:-iPhone 18 Pro}"
PAD="${PAD:-iPad Pro 13-inch (M5)}"
sh build-rust.sh debug
xcodegen generate -q
mkdir -p build
run() {  # <destination name> <result name> [xcodebuild args...]
  dest="$1"; name="$2"; res="build/$name.xcresult"; shift 2
  if [ -e "$res" ]; then mv "$res" "build/old-$(date +%s)-$name.xcresult"; fi
  xcodebuild -project UniversalClipboard.xcodeproj -scheme UniversalClipboard \
    -sdk iphonesimulator -destination "platform=iOS Simulator,name=$dest" \
    -derivedDataPath build/dd -resultBundlePath "$res" "$@" test 2>&1 \
    | grep -E "error:|Test Case.*(passed|failed|skipped)|TEST (SUCCEEDED|FAILED)" || true
  mkdir -p build/screens
  out=$(mktemp -d "build/screens/$name.XXXX")
  xcrun xcresulttool export attachments --path "$res" --output-path "$out" >/dev/null 2>&1 || true
}
# 1. Unit and screen tests, iPhone and iPad.
[ -n "${LIVE_ONLY:-}${PAD_ONLY:-}" ] || run "$PHONE" phone -skip-testing:AppUITests/LiveTests
[ -n "${LIVE_ONLY:-}" ] || run "$PAD" pad -only-testing:AppUITests/ScreenTests
# 2. Live test against a desktop agent on loopback (fake clipboard, file keys).
(cd "$ROOT" && cargo build -q -p uc-agent -p uc-cli)
W=$(mktemp -d "${TMPDIR:-/tmp}/ucios.XXXX")
AG=""; PS=""; LOOP=""
stop() { for p in $AG $PS $LOOP; do kill "$p" 2>/dev/null || true; done; }
trap stop EXIT
mkdir -p "$W/m"
UCLIP_PROFILE=iosl UCLIP_STATE_DIR="$W/m" UCLIP_TEST_KEYSTORE=file UCLIP_TEST_LOOPBACK=127.0.0.1 \
  UCLIP_TEST_FAST=1 UCLIP_NO_START=1 "$T/debug/uc-agent" </dev/null >/dev/null 2>&1 &
AG=$!
for i in $(seq 1 50); do [ -S "$W/m/agent.sock" ] && break; sleep 0.1; done
UCLIP_PROFILE=iosl UCLIP_STATE_DIR="$W/m" UCLIP_NO_START=1 "$T/debug/uc" pair show --json > "$W/pair.json" 2>/dev/null &
PS=$!
for i in $(seq 1 50); do [ -s "$W/pair.json" ] && break; sleep 0.1; done
CODE=$(head -1 "$W/pair.json" | python3 -c 'import json,sys;print(json.load(sys.stdin)["code"].replace(" ",""))')
PORT=$(head -1 "$W/pair.json" | python3 -c 'import json,sys;print(json.load(sys.stdin)["port"])')
IPC="python3 $ROOT/crates/uc-mobile/swift-smoke/ipc.py $W/m/agent.sock"
( for i in $(seq 1 900); do
    if $IPC debug.clipboard | grep -q '"from the simulator"'; then
      echo "desktop has the simulator's copy"; $IPC debug.copy '{"text":"from the mac"}' >/dev/null; break
    fi
    sleep 0.2
  done ) &
LOOP=$!
export TEST_RUNNER_UC_CODE="$CODE" TEST_RUNNER_UC_PORT="$PORT" TEST_RUNNER_UC_RUN="$(date +%s)"
run "$PHONE" live -only-testing:AppUITests/LiveTests
xcrun simctl shutdown all 2>/dev/null || true
echo "screens: $IOS/build/screens"
