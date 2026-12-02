#!/bin/bash
# Usage: scripts/build-dmg.sh [path/to/Zonepad.app]
# Packs a built Zonepad.app (default dist/Zonepad.app, from scripts/build-app.sh) into
# dist/Zonepad-<version>-<commit>.dmg with an /Applications link for drag-install. Writes only to dist/.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in -*) echo "usage: scripts/build-dmg.sh [path/to/Zonepad.app]" >&2; exit 64 ;; esac
APP="${1:-dist/Zonepad.app}"
[ -d "$APP" ] || { echo "missing $APP; run scripts/build-app.sh first" >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
OUT="dist/Zonepad-$VERSION-$COMMIT.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/Zonepad.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "$OUT"
hdiutil create -quiet -volname "Zonepad $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT"
hdiutil verify -quiet "$OUT"
echo "dmg: $PWD/$OUT"
