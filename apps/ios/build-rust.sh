#!/bin/sh
# Builds the Rust core for the iPhone and iPad app: the static library of uc-mobile for the
# device and the Simulator, the UniFFI Swift bindings and UcMobile.xcframework.
# Output (git-ignored): apps/ios/Generated/uc_mobile.swift, apps/ios/UcMobile.xcframework.
# Usage: sh apps/ios/build-rust.sh [debug|release]   (default release)
set -eu
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
export PATH="$HOME/.cargo/bin:$PATH"
T="${CARGO_TARGET_DIR:-$ROOT/target}"
MODE="${1:-release}"
FLAG=""; [ "$MODE" = release ] && FLAG="--release"
# iOS 18 is the lowest version (plan section 1). The C parts (ring, blake3) need it too.
export IPHONEOS_DEPLOYMENT_TARGET=18.0
export CFLAGS_aarch64_apple_ios="-mios-version-min=18.0"
export CFLAGS_aarch64_apple_ios_sim="-mios-simulator-version-min=18.0"
for TGT in aarch64-apple-ios aarch64-apple-ios-sim; do
  cargo rustc -q -p uc-mobile --lib --crate-type staticlib $FLAG --target "$TGT"
done
OUT=apps/ios/Generated
rm -rf "$OUT" apps/ios/UcMobile.xcframework
mkdir -p "$OUT/headers"
cargo run -q -p uc-mobile --features bindgen --bin uniffi-bindgen -- generate \
  --library "$T/aarch64-apple-ios-sim/$MODE/libuc_mobile.a" --language swift --out-dir "$OUT"
mv "$OUT/uc_mobileFFI.h" "$OUT/headers/"
mv "$OUT/uc_mobileFFI.modulemap" "$OUT/headers/module.modulemap"
xcodebuild -create-xcframework \
  -library "$T/aarch64-apple-ios/$MODE/libuc_mobile.a" -headers "$OUT/headers" \
  -library "$T/aarch64-apple-ios-sim/$MODE/libuc_mobile.a" -headers "$OUT/headers" \
  -output apps/ios/UcMobile.xcframework >/dev/null
echo "UcMobile.xcframework and $OUT/uc_mobile.swift ($MODE)"
