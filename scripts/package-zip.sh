#!/bin/bash
# Usage: scripts/package-zip.sh <path/to/Zonepad.app> <out-dir>
# Writes <out-dir>/Zonepad-<version>.zip (ditto, keeps the bundle and its signature intact) and
# <out-dir>/Zonepad-<version>.zip.sha256 (`shasum -a 256` format) for scripts/install.sh (spec §19.8).
set -euo pipefail
[ $# -eq 2 ] || { echo "usage: scripts/package-zip.sh <Zonepad.app> <out-dir>" >&2; exit 64; }
APP="$1"; OUT_DIR="$2"
[ -d "$APP" ] || { echo "missing $APP; run scripts/build-app.sh first" >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
mkdir -p "$OUT_DIR"
ZIP="$OUT_DIR/Zonepad-$VERSION.zip"
rm -f "$ZIP" "$ZIP.sha256"
ditto -c -k --keepParent "$APP" "$ZIP"
(cd "$OUT_DIR" && shasum -a 256 "Zonepad-$VERSION.zip" > "Zonepad-$VERSION.zip.sha256")
echo "zip: $ZIP"
echo "sha256: $ZIP.sha256"
