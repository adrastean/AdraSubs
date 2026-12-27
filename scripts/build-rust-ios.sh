#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}"
export CARGO_TARGET_DIR="$ROOT_DIR/core/target"

generated="$ROOT_DIR/ios/Generated"
frameworks="$ROOT_DIR/ios/Frameworks"
xcframework="$frameworks/SubForgeCoreFFI.xcframework"
headers="$ROOT_DIR/build/xcf-headers"
library="$CARGO_TARGET_DIR/aarch64-apple-ios/release/libsubforge_core.a"

rm -rf "$generated" "$xcframework" "$headers"
mkdir -p "$generated" "$frameworks" "$headers"

cargo build --manifest-path "$ROOT_DIR/core/Cargo.toml" --release --lib

(
    cd "$ROOT_DIR/core" && cargo run --features cli --bin uniffi-bindgen -- generate \
        --library "$ROOT_DIR/core/target/release/libsubforge_core.dylib" \
        --language swift --out-dir "$ROOT_DIR/ios/Generated"
)

test -s "$generated/subforge_core.swift"

IPHONEOS_DEPLOYMENT_TARGET="$IPHONEOS_DEPLOYMENT_TARGET" \
    cargo build --manifest-path "$ROOT_DIR/core/Cargo.toml" \
    --target aarch64-apple-ios --release --lib

cp "$generated/subforge_coreFFI.h" "$headers/subforge_coreFFI.h"
cp "$generated/subforge_coreFFI.modulemap" "$headers/module.modulemap"
rm "$generated/subforge_coreFFI.h" "$generated/subforge_coreFFI.modulemap"

xcodebuild -create-xcframework \
    -library "$library" \
    -headers "$headers" \
    -output "$xcframework"

ls -la "$generated" "$frameworks"
file "$library"
