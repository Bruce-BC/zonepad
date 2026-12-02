#!/bin/bash
# Usage: scripts/install-local.sh [--dry-run]
# Copies dist/Zonepad.app to ~/Applications and links ~/.local/bin/zonepad. User-run; the executor only uses --dry-run.
set -euo pipefail
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    *) echo "unknown argument: $arg" >&2; echo "usage: scripts/install-local.sh [--dry-run]" >&2; exit 64 ;;
  esac
done
cd "$(dirname "$0")/.."
SRC="$PWD/dist/Zonepad.app"
DEST="$HOME/Applications/Zonepad.app"
LINK="$HOME/.local/bin/zonepad"
echo "copy:    $SRC -> $DEST"
echo "symlink: $LINK -> $DEST/Contents/MacOS/zonepad"
# never replace a real file (another zonepad build, a user script) with the symlink
if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
  echo "refusing: $LINK exists and is not a symlink; move it away first" >&2; exit 1
fi
if [ "$DRY_RUN" = 1 ]; then echo "dry-run: nothing written"; exit 0; fi
[ -d "$SRC" ] || { echo "missing $SRC; run scripts/build-app.sh first" >&2; exit 1; }
if pgrep -x zonepad >/dev/null 2>&1; then
  echo "zonepad is running; run 'zonepad quit' first" >&2; exit 1
fi
mkdir -p "$HOME/Applications" "$HOME/.local/bin"
rm -rf "$DEST"
cp -R "$SRC" "$DEST"
ln -sfn "$DEST/Contents/MacOS/zonepad" "$LINK"
# an ad-hoc signature (designated requirement = cdhash) loses the Accessibility grant on every install
if codesign -dr - "$DEST" 2>&1 | grep -q 'cdhash'; then
  echo "warning: $DEST is ad-hoc signed; Accessibility must be approved again (run scripts/create-dev-certificate.sh --yes, then rebuild)" >&2
fi
echo "installed. Open ~/Applications/Zonepad.app and approve Accessibility (README)."
