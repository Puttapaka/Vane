#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Vane.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "Building Vane (release)..."
cd "$ROOT_DIR"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-module-cache}"
export SWIFT_MODULECACHE_PATH="${SWIFT_MODULECACHE_PATH:-/tmp/swift-module-cache}"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFT_MODULECACHE_PATH"
swift build --disable-sandbox -c release -Xswiftc -gnone

echo "Assembling Vane.app..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS" "$RESOURCES"

cp "$ROOT_DIR/.build/release/Vane" "$MACOS/Vane"
cp "$ROOT_DIR/.build/release/vane-smc-helper" "$MACOS/vane-smc-helper"
chmod +x "$MACOS/Vane" "$MACOS/vane-smc-helper"
# Debug symbols record the folder the app was built in, including the user name.
strip -S -x "$MACOS/Vane" "$MACOS/vane-smc-helper"

cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT_DIR/LICENSE" "$ROOT_DIR/NOTICE.md" "$RESOURCES/"

swift "$ROOT_DIR/scripts/generate_icon.swift" "$RESOURCES/AppIcon.icns"
rm -rf "$BUILD_DIR/AppIcon.iconset"

# Ad-hoc signature only: no Apple account or certificate is involved.
codesign --force --options runtime --sign - "$MACOS/vane-smc-helper"
codesign --force --options runtime --sign - "$APP_BUNDLE"
codesign --verify --strict --deep "$APP_BUNDLE"

echo "Done! App bundle ready at: $APP_BUNDLE"
