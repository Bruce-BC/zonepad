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
echo "quit:    a running zonepad first (zonepad quit, then SIGTERM, then SIGKILL for one in $DEST); exit 1 if it keeps running"
# never replace a real file (another zonepad build, a user script) with the symlink
if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
  echo "refusing: $LINK exists and is not a symlink; move it away first" >&2; exit 1
fi
if [ "$DRY_RUN" = 1 ]; then echo "dry-run: nothing written"; exit 0; fi
[ -d "$SRC" ] || { echo "missing $SRC; run scripts/build-app.sh first" >&2; exit 1; }
# a running zonepad is quit the normal way first (spec §21.3: its run marker goes away, no false ZE901 at the next
# launch); SIGTERM, then SIGKILL (hung), only for one running from $DEST; anything still running = nothing installed, exit 1 (never silent)
WAS_RUNNING=0
if pgrep -x zonepad >/dev/null 2>&1; then
  WAS_RUNNING=1
  echo "quitting the running zonepad"
  QUIT="$DEST/Contents/MacOS/zonepad"; [ -x "$QUIT" ] || QUIT="$SRC/Contents/MacOS/zonepad"
  "$QUIT" quit >/dev/null 2>&1 || true
  for _ in $(seq 1 50); do pgrep -x zonepad >/dev/null 2>&1 || break; sleep 0.1; done
  if pgrep -x zonepad >/dev/null 2>&1; then
    PIDS="$(ps -axo pid=,comm= | awk -v pre="$DEST/Contents/MacOS/" '{ pid=$1; sub(/^[ \t]*[0-9]+[ \t]+/, ""); if (index($0, pre) == 1) print pid }')"
    # shellcheck disable=SC2086
    [ -z "$PIDS" ] || kill -TERM $PIDS 2>/dev/null || true
    for _ in $(seq 1 50); do pgrep -x zonepad >/dev/null 2>&1 || break; sleep 0.1; done
  fi
  if pgrep -x zonepad >/dev/null 2>&1; then
    # review M1: a hung app answers neither quit nor SIGTERM — SIGKILL, only to pids whose executable is inside
    # $DEST (its run marker stays: the next launch reports ZE901, a real hang)
    PIDS="$(ps -axo pid=,comm= | awk -v pre="$DEST/Contents/MacOS/" '{ pid=$1; sub(/^[ \t]*[0-9]+[ \t]+/, ""); if (index($0, pre) == 1) print pid }')"
    if [ -n "$PIDS" ]; then
      echo "zonepad did not answer quit or SIGTERM; sending SIGKILL to pid(s) $(echo $PIDS) (inside $DEST only)"
      # shellcheck disable=SC2086
      kill -KILL $PIDS 2>/dev/null || true
      for _ in $(seq 1 50); do pgrep -x zonepad >/dev/null 2>&1 || break; sleep 0.1; done
    fi
  fi
  if pgrep -x zonepad >/dev/null 2>&1; then
    echo "zonepad is still running (pids: $(pgrep -x zonepad | tr '\n' ' ')); nothing was installed" >&2; exit 1
  fi
fi
mkdir -p "$HOME/Applications" "$HOME/.local/bin"
rm -rf "$DEST"
cp -R "$SRC" "$DEST"
ln -sfn "$DEST/Contents/MacOS/zonepad" "$LINK"
# an ad-hoc signature (designated requirement = cdhash) loses the Accessibility grant on every install
if codesign -dr - "$DEST" 2>&1 | grep -q 'cdhash'; then
  echo "warning: $DEST is ad-hoc signed; Accessibility must be approved again (run scripts/create-dev-certificate.sh --yes, then rebuild)" >&2
fi
echo "installed: $DEST ($(/usr/libexec/PlistBuddy -c 'Print :ZonepadBuildCommit' "$DEST/Contents/Info.plist" 2>/dev/null || echo 'build unknown'))"
if [ "$WAS_RUNNING" = 1 ]; then
  open "$DEST" && echo "relaunched (it was running before the install)"
else
  echo "Open ~/Applications/Zonepad.app and approve Accessibility (README)."
fi
