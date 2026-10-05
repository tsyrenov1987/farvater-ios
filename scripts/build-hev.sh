#!/bin/sh
# Builds hev-socks5-tunnel (git submodule) into Frameworks/HevSocks5Tunnel.xcframework
# for iPhone and the Apple-silicon simulator. The upstream build-apple.sh also builds
# macOS and tvOS; this keeps the two slices the app ships and tests with.
set -e
APP=$(cd "$(dirname "$0")/.." && pwd)
OUT="$APP/Frameworks/HevSocks5Tunnel.xcframework"
# make breaks on spaces in paths: build in a temporary copy.
WORK=$(mktemp -d /tmp/hev.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
cp -R "$APP/hev-socks5-tunnel" "$WORK/src"
cd "$WORK/src"

slice() { # sdk arch min-version-flag
  make clean >/dev/null
  nice -n 10 make -j4 PP="xcrun --sdk $1 clang" CC="xcrun --sdk $1 clang" \
    CFLAGS="-arch $2 $3 -O2" LFLAGS="-arch $2 $3 -Wl,-Bsymbolic-functions" static >/dev/null
  mkdir -p "$WORK/$1"
  libtool -static -o "$WORK/$1/libhev-socks5-tunnel.a" bin/libhev-socks5-tunnel.a \
    third-part/lwip/bin/liblwip.a third-part/yaml/bin/libyaml.a third-part/hev-task-system/bin/libhev-task-system.a
}
slice iphoneos arm64 -mios-version-min=17.0
slice iphonesimulator arm64 -mios-simulator-version-min=17.0

mkdir -p "$WORK/include/HevSocks5Tunnel"
cp src/hev-main.h module.modulemap "$WORK/include/HevSocks5Tunnel/"
rm -rf "$OUT"
xcodebuild -create-xcframework \
  -library "$WORK/iphoneos/libhev-socks5-tunnel.a" -headers "$WORK/include" \
  -library "$WORK/iphonesimulator/libhev-socks5-tunnel.a" -headers "$WORK/include" \
  -output "$OUT" >/dev/null
echo "hev: $(du -sh "$OUT" | cut -f1)"
