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
    --target aarch64-apple-ios --release --lib --message-format=json-render-diagnostics \
    > "$ROOT_DIR/build/ios-cargo.jsonl"

# lua-src uses static:-bundle, so rustc leaves Lua out of the staticlib.
# Resolve this build's iOS archive from Cargo, including on cache hits.
lua_archive="$(python3 - "$ROOT_DIR/build/ios-cargo.jsonl" <<'PY'
import json, pathlib, sys
with open(sys.argv[1]) as messages:
    for entry in map(json.loads, messages):
        if entry.get("reason") != "build-script-executed" or "mlua-sys" not in entry["package_id"]:
            continue
        for path in entry["linked_paths"]:
            archive = pathlib.Path(path.split("=", 1)[-1]) / "liblua5.4.a"
            if archive.is_file() and "aarch64-apple-ios" in archive.parts:
                print(archive)
                sys.exit(0)
sys.exit("Missing Lua 5.4 iOS archive")
PY
)"
combined="$ROOT_DIR/build/libsubforge_core.a"
xcrun libtool -static -o "$combined" "$library" "$lua_archive"

cp "$generated/subforge_coreFFI.h" "$headers/subforge_coreFFI.h"
cp "$generated/subforge_coreFFI.modulemap" "$headers/module.modulemap"
rm "$generated/subforge_coreFFI.h" "$generated/subforge_coreFFI.modulemap"

xcodebuild -create-xcframework \
    -library "$combined" \
    -headers "$headers" \
    -output "$xcframework"

ls -la "$generated" "$frameworks"
file "$combined"
