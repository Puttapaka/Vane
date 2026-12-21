#!/usr/bin/env bash
# Builds Vane and packs it for a GitHub release: build/Vane-<version>.zip plus its SHA-256.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT_DIR/scripts/build_app.sh"

cd "$ROOT_DIR/build"
if grep -rqa "$HOME" Vane.app; then
    echo "Stopped: Vane.app contains the path of your home folder." >&2
    exit 1
fi
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Vane.app/Contents/Info.plist)"
ZIP="Vane-$VERSION.zip"
rm -f "$ZIP" "$ZIP.sha256"
ditto -c -k --norsrc --noextattr --keepParent Vane.app "$ZIP"
shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
