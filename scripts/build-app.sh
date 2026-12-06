#!/usr/bin/env bash
#
# Builds Cadence.app into ./build.
#
#   scripts/build-app.sh                 # native architecture
#   UNIVERSAL=1 scripts/build-app.sh     # arm64 + x86_64 (requires Xcode)
#   VERSION=1.2.0 scripts/build-app.sh   # stamp the bundle version
#
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Cadence"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

swift_flags=(-c release)
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
    swift_flags+=(--arch arm64 --arch x86_64)
fi

echo "==> Compiling"
swift build "${swift_flags[@]}"
BIN="$(swift build "${swift_flags[@]}" --show-bin-path)/$APP_NAME"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [[ -n "${VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION#v}" "$APP/Contents/Info.plist"
fi

echo "==> Generating icon"
ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Resources/AppIcon-1024.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Resources/AppIcon-1024.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

echo "==> Signing (ad hoc)"
codesign --force --sign - "$APP" >/dev/null
touch "$APP"

echo "Built $APP"
