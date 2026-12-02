#!/bin/bash
# Usage: scripts/build-app.sh [--dry-run]
# Builds the release product and assembles dist/Zonepad.app (writes only under dist/ and .build/).
# Signing identity: $ZONEPAD_SIGN_IDENTITY, else "zonepad-dev" if present in the keychain, else ad-hoc "-".
set -euo pipefail
cd "$(dirname "$0")/.."
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

choose_identity() {
  if [ -n "${ZONEPAD_SIGN_IDENTITY:-}" ]; then echo "$ZONEPAD_SIGN_IDENTITY"; return; fi
  if security find-identity -v -p codesigning 2>/dev/null | grep -q '"zonepad-dev"'; then echo "zonepad-dev"; else echo "-"; fi
}
IDENTITY="$(choose_identity)"
APP="dist/Zonepad.app"
SPM=(--scratch-path .build --cache-path .build/spm-cache)

echo "identity: $IDENTITY$([ "$IDENTITY" = "-" ] && echo ' (ad-hoc: Accessibility grant must be redone after every rebuild)')"
echo "bundle:   $PWD/$APP"
if [ "$DRY" = 1 ]; then echo "dry-run: nothing built"; exit 0; fi

swift build "${SPM[@]}" -c release
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/zonepad "$APP/Contents/MacOS/zonepad"
cp Resources/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --sign "$IDENTITY" --identifier dev.zonepad.Zonepad "$APP"
echo "built: $PWD/$APP"
