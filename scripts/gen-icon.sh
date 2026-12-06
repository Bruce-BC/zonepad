#!/bin/bash
# Usage: scripts/gen-icon.sh
# spec §19.4 ZP-61: renders the app icon SVG into Resources/AppIcon.icns (16–512 pt, @1x and @2x) for Finder, Dock,
# Spotlight and the dmg. Local only (needs rsvg-convert: brew install librsvg); CI never runs this, it ships the
# committed AppIcon.icns. Commit the file it writes. To use another design, change ICON_SVG and run it again.
set -euo pipefail
cd "$(dirname "$0")/.."
ICON_SVG="design/icon/drafts/a-tile-face.svg"
OUT="Resources/AppIcon.icns"
command -v rsvg-convert >/dev/null || { echo "FAIL: rsvg-convert missing (brew install librsvg)" >&2; exit 1; }
[ -f "$ICON_SVG" ] || { echo "FAIL: $ICON_SVG missing" >&2; exit 1; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"
for pt in 16 32 128 256 512; do
  rsvg-convert -w "$pt" -h "$pt" "$ICON_SVG" -o "$SET/icon_${pt}x${pt}.png"
  rsvg-convert -w $((pt * 2)) -h $((pt * 2)) "$ICON_SVG" -o "$SET/icon_${pt}x${pt}@2x.png"
done
iconutil -c icns "$SET" -o "$OUT"
echo "wrote $OUT ($(stat -f %z "$OUT") bytes) from $ICON_SVG"
