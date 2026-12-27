#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET
IOS_VERSION=16.0
FRAMEWORKS="$ROOT_DIR/ios/Frameworks"
XCFRAMEWORK="$FRAMEWORKS/LibAss.xcframework"
SLICE="$XCFRAMEWORK/ios-arm64"
BUILD_DIR="$ROOT_DIR/build/libass"
HEADERS_DIR="$ROOT_DIR/build/libass-headers"
MODULE_DIR="$HEADERS_DIR/LibAss"
PREFIX="$BUILD_DIR/prefix"
BUNDLE_LIB="$BUILD_DIR/libass_bundle.a"

if [[ "${FORCE_REBUILD_LIBASS:-0}" != 1 &&
      -s "$SLICE/Headers/LibAss/ass/ass.h" &&
      -s "$SLICE/Headers/LibAss/ass/ass_types.h" ]] &&
    plutil -lint "$XCFRAMEWORK/Info.plist" &&
    grep -q '^module LibAss {' "$SLICE/Headers/LibAss/module.modulemap" &&
    xcrun lipo "$SLICE/libass_bundle.a" -verify_arch arm64; then
    file "$SLICE/libass_bundle.a"
    ls -la "$FRAMEWORKS"
    exit 0
fi

if [[ "${1:-}" == "--check-cache" ]]; then
    exit 1
fi

rm -rf "$BUILD_DIR" "$HEADERS_DIR" "$XCFRAMEWORK"
mkdir -p "$PREFIX" "$MODULE_DIR/ass" "$FRAMEWORKS"
cd "$BUILD_DIR"

export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
unset PKG_CONFIG_PATH PKG_CONFIG_SYSROOT_DIR
MACOS_SDK="$(xcrun --sdk macosx --show-sdk-path)"
MACOS_CC="$(xcrun --sdk macosx --find clang)"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANG="$(xcrun --sdk iphoneos --find clang)"
CLANGXX="$(xcrun --sdk iphoneos --find clang++)"
JOBS="$(sysctl -n hw.ncpu)"
TARGET="arm64-apple-ios$IOS_VERSION"

host_env() {
    env -u SDKROOT -u IPHONEOS_DEPLOYMENT_TARGET \
        -u CC -u CXX -u CFLAGS -u CXXFLAGS -u CPPFLAGS -u LDFLAGS "$@"
}

download() {
    mkdir -p "$1"
    curl -fsSL --retry 3 "$2" | tar -xf - --strip-components=1 -C "$1"
}

download freetype https://download.savannah.gnu.org/releases/freetype/freetype-2.13.3.tar.gz
download fribidi https://github.com/fribidi/fribidi/releases/download/v1.0.16/fribidi-1.0.16.tar.xz
download harfbuzz https://github.com/harfbuzz/harfbuzz/releases/download/11.2.1/harfbuzz-11.2.1.tar.xz
download libass https://github.com/libass/libass/releases/download/0.17.3/libass-0.17.3.tar.xz

build_autotools() (
    cd "$1"
    shift
    host_env CC="$CLANG -target $TARGET -isysroot $SDK" CFLAGS="-O2" \
        CC_BUILD="$MACOS_CC -isysroot $MACOS_SDK" \
        ./configure --host=aarch64-apple-darwin --prefix="$PREFIX" \
        --disable-shared --enable-static "$@"
    host_env make -j"$JOBS" CC_BUILD="$MACOS_CC -isysroot $MACOS_SDK" \
        CCexe="$MACOS_CC -isysroot $MACOS_SDK"
    host_env make install CC_BUILD="$MACOS_CC -isysroot $MACOS_SDK" \
        CCexe="$MACOS_CC -isysroot $MACOS_SDK"
)

build_autotools freetype --without-harfbuzz --without-png --without-bzip2 \
    --without-brotli --without-old-mac-fonts --with-zlib=yes

cat > ios.ini <<EOF
[binaries]
c = ['$CLANG', '-target', '$TARGET', '-isysroot', '$SDK']
cpp = ['$CLANGXX', '-target', '$TARGET', '-isysroot', '$SDK']
ar = '$(xcrun --find ar)'
strip = '$(xcrun --find strip)'
pkg-config = '$(command -v pkg-config)'

[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'arm64'
endian = 'little'

[properties]
needs_exe_wrapper = true
pkg_config_libdir = ['$PKG_CONFIG_LIBDIR']
EOF

build_meson() {
    local name="$1"
    shift
    host_env meson setup "$name-build" "$name" --cross-file "$BUILD_DIR/ios.ini" \
        --prefix "$PREFIX" --libdir lib --buildtype release --default-library static "$@"
    host_env meson compile -C "$name-build" -j "$JOBS"
    host_env meson install -C "$name-build"
}

build_meson fribidi -Ddocs=false -Dtests=false -Dbin=false
build_meson harfbuzz -Dfreetype=enabled -Dcoretext=enabled \
    -Ddocs=disabled -Dtests=disabled -Dutilities=disabled -Dintrospection=disabled \
    -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dicu=disabled

build_autotools libass --disable-fontconfig --disable-libunibreak \
    --disable-asm --enable-coretext

(
    cd "$PREFIX/lib"
    xcrun libtool -static -o "$BUNDLE_LIB" libass.a libfreetype.a libfribidi.a libharfbuzz.a
)

cp "$PREFIX/include/ass/ass.h" "$PREFIX/include/ass/ass_types.h" "$MODULE_DIR/ass/"
cat > "$MODULE_DIR/module.modulemap" <<'EOF'
module LibAss {
    header "ass/ass.h"
    header "ass/ass_types.h"
    export *
}
EOF

xcodebuild -create-xcframework -library "$BUNDLE_LIB" \
    -headers "$HEADERS_DIR" -output "$XCFRAMEWORK"

file "$BUNDLE_LIB"
ls -la "$FRAMEWORKS"
