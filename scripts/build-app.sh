#!/bin/bash
# Usage: scripts/build-app.sh [--dry-run | --support-only]
# Builds the release product and assembles dist/Zonepad.app. Writes under dist/ and .build/, and (spec §26.6) the
# support-link files generated from support.json: README.md's badge block and docs/public-repo/.github/FUNDING.yml —
# each only when its content changes. A support-link problem never stops the build (a warning; the app hides a wrong
# value). --support-only runs just that step (tests); --dry-run prints the plan and writes nothing.
# Signing identity: $ZONEPAD_SIGN_IDENTITY, else "zonepad-dev" if present in the keychain, else ad-hoc "-".
# License check (spec §26.2 ZP-66): default off = the free build (no trial, no key, no license menu, no license.json).
# ZONEPAD_LICENSE_CHECK=on builds the dormant licensed variant, for checking the kept code only (never shipped).
set -euo pipefail
cd "$(dirname "$0")/.."
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

# spec §26.6: support.json is the one place the donation links are edited — README badges and FUNDING.yml follow
# here (lenient: warnings only, README left alone without exactly one marker pair). Never stops the build or CI.
support_step() {
  scripts/gen-support.sh --lenient || echo "warning: support links not regenerated (gen-support.sh exit $?) — build continues" >&2
}
if [ "${1:-}" = "--support-only" ]; then support_step; exit 0; fi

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
LICENSE_CHECK="${ZONEPAD_LICENSE_CHECK:-off}"
case "$LICENSE_CHECK" in
  off) LICENSE_FLAGS=(-Xswiftc -DZONEPAD_NO_LICENSE) ;;
  on) ;;
  *) echo "ZONEPAD_LICENSE_CHECK must be on or off (got '${ZONEPAD_LICENSE_CHECK}')" >&2; exit 64 ;;
esac

echo "identity: $IDENTITY$([ "$IDENTITY" = "-" ] && echo ' (ad-hoc: Accessibility grant must be redone after every rebuild)')"
echo "bundle:   $PWD/$APP"
echo "license:  $LICENSE_CHECK$([ "$LICENSE_CHECK" = off ] && echo ' (free build)' || echo ' (dormant licensed variant, not for release)')"
if [ "$DRY" = 1 ]; then echo "dry-run: nothing built"; exit 0; fi

support_step
swift build "${SPM[@]}" -c release ${LICENSE_FLAGS[@]+"${LICENSE_FLAGS[@]}"}
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/zonepad "$APP/Contents/MacOS/zonepad"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# spec §21.5: 「버그 보고…」 opens this guideline while no issue repository is set ([report] issues_repo)
cp docs/BUG_REPORTING.md "$APP/Contents/Resources/BUG_REPORTING.md"
# §26.6: menu · Support tab · `zonepad support` read this copy (always included; the app hides a wrong value)
cp support.json "$APP/Contents/Resources/support.json" 2>/dev/null \
  || echo "warning: support.json missing — the app shows no donation links" >&2
# build stamp (spec §16.6b): the commit this bundle was built from; -dirty when the tree had uncommitted changes
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [ -n "$(git status --porcelain --untracked-files=no -- Sources Package.swift Package.resolved Resources 2>/dev/null)" ]; then COMMIT="$COMMIT-dirty"; fi
/usr/libexec/PlistBuddy -c "Add :ZonepadBuildCommit string $COMMIT" "$APP/Contents/Info.plist"
echo "commit:   $COMMIT"
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --sign "$IDENTITY" --identifier dev.zonepad.Zonepad "$APP"
echo "built: $PWD/$APP"
