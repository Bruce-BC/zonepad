#!/bin/bash
# Usage: scripts/gen-demo.sh
# spec §28.3 ZP-103: renders the README demo GIFs (docs/media/<name>.gif + <name>-still.png, the names below) from
# the real overlay and settings window — no screen recording, no permission, no user action — then checks each is
# 800 px wide and at most 2 MB. Local only: CI never runs this (its plain `swift test` checks the scenes' keys
# against the current key table instead and fails when the GIFs need making again). Needs a logged-in session
# (the window server draws the settings window). Commit the files it writes.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
LIMIT=2000000
NAMES="place merge focus multi picker hints favorites wildcard swap hotswap esc split-editor monitor-order settings modes language"

LOG="$(mktemp -t zonepad-gen-demo)"
trap 'rm -f "$LOG"' EXIT
if ! ZONEPAD_WRITE_DEMO=1 swift test --filter 'DemoGIFTests/testWriteDemoGIFs' >"$LOG" 2>&1; then
  grep -E 'error|failed' "$LOG" >&2 || tail -n 30 "$LOG" >&2
  echo "FAIL: rendering the demo GIFs failed" >&2
  exit 1
fi
grep -E '^demo:' "$LOG" || true

status=0
# keep in step with DemoGIFTests.names (DemoScene.tour + SettingsDemo.scripts)
for name in $NAMES; do
  gif="docs/media/$name.gif"
  still="docs/media/$name-still.png"
  if [ ! -f "$gif" ] || [ ! -f "$still" ]; then echo "FAIL: $gif or $still missing" >&2; status=1; continue; fi
  bytes=$(stat -f %z "$gif")
  width=$(sips -g pixelWidth "$gif" | awk '/pixelWidth/ {print $2}')
  if [ "$width" != "800" ]; then echo "FAIL: $gif is $width px wide (want 800)" >&2; status=1; fi
  if [ "$bytes" -gt "$LIMIT" ]; then echo "FAIL: $gif is $bytes bytes (limit $LIMIT)" >&2; status=1; fi
  echo "ok:   $gif  ${bytes} bytes  ${width} px"
done
# the scene and committed-file checks the ordinary `swift test` runs
if ! swift test --filter 'DemoGIFTests' >"$LOG" 2>&1; then
  grep -E 'error' "$LOG" >&2 || tail -n 30 "$LOG" >&2
  echo "FAIL: DemoGIFTests" >&2
  status=1
else
  echo "ok:   DemoGIFTests pass"
fi
exit $status
