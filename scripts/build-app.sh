#!/bin/bash
# Usage: scripts/build-app.sh [--dry-run]
# Builds the release product and assembles dist/Zonepad.app (writes only under dist/ and .build/).
# Signing identity: $ZONEPAD_SIGN_IDENTITY, else "zonepad-dev" if present in the keychain, else ad-hoc "-".
# ZONEPAD_LICENSE_CHECK=off builds the license-free final build (spec §18.9 1: no trial, no key, no license menu).
set -euo pipefail
cd "$(dirname "$0")/.."
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

choose_identity() {
  if [ -n "${ZONEPAD_SIGN_IDENTITY:-}" ]; then echo "$ZONEPAD_SIGN_IDENTITY"; return; fi
  # without -v: a self-signed zonepad-dev is listed as CSSMERR_TP_NOT_TRUSTED, yet codesign signs with it and the
  # designated requirement (certificate leaf hash) stays the same across rebuilds, which is what the grant keys on
  # read the whole list first: with pipefail, `security … | grep -q` fails whenever grep exits before security
  # finishes writing (SIGPIPE), which silently fell back to ad-hoc and dropped the Accessibility grant
  local ids
  ids="$(security find-identity -p codesigning 2>/dev/null || true)"
  case "$ids" in *'"zonepad-dev"'*) echo "zonepad-dev" ;; *) echo "-" ;; esac
}
IDENTITY="$(choose_identity)"
APP="dist/Zonepad.app"
SPM=(--scratch-path .build --cache-path .build/spm-cache)
LICENSE_FLAGS=()
case "${ZONEPAD_LICENSE_CHECK:-on}" in
  off) LICENSE_FLAGS=(-Xswiftc -DZONEPAD_NO_LICENSE) ;;
  on) ;;
  *) echo "ZONEPAD_LICENSE_CHECK must be on or off (got '${ZONEPAD_LICENSE_CHECK}')" >&2; exit 64 ;;
esac

echo "identity: $IDENTITY$([ "$IDENTITY" = "-" ] && echo ' (ad-hoc: Accessibility grant must be redone after every rebuild)')"
echo "bundle:   $PWD/$APP"
echo "license:  ${ZONEPAD_LICENSE_CHECK:-on}$([ "${ZONEPAD_LICENSE_CHECK:-on}" = off ] && echo ' (license-free final build)')"
if [ "$DRY" = 1 ]; then echo "dry-run: nothing built"; exit 0; fi

swift build "${SPM[@]}" -c release ${LICENSE_FLAGS[@]+"${LICENSE_FLAGS[@]}"}
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/zonepad "$APP/Contents/MacOS/zonepad"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# build stamp (spec §16.6b): the commit this bundle was built from; -dirty when the tree had uncommitted changes
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [ -n "$(git status --porcelain --untracked-files=no -- Sources Package.swift Package.resolved Resources 2>/dev/null)" ]; then COMMIT="$COMMIT-dirty"; fi
/usr/libexec/PlistBuddy -c "Add :ZonepadBuildCommit string $COMMIT" "$APP/Contents/Info.plist"
echo "commit:   $COMMIT"
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --sign "$IDENTITY" --identifier dev.zonepad.Zonepad "$APP"
echo "built: $PWD/$APP"
