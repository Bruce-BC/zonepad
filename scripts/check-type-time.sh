#!/bin/bash
# Usage: scripts/check-type-time.sh [limit-ms]  (default 300)
# spec §25.9 ZP-102: fails when any expression (sources and tests) takes longer than the limit to type-check.
# The CI runner's older compiler gave up on a long `+` chain that the local one typed in time; a warning at 300 ms
# here catches such an expression before a push. Builds in its own scratch folder so the normal .build stays as is,
# and always from clean so every file is type-checked (an incremental build skips unchanged files).
set -u
LIMIT="${1:-300}"
SCRATCH="${ZONEPAD_TYPECHECK_SCRATCH:-.build/type-time}"
LOG="$(mktemp -t zonepad-type-time)"
trap 'rm -f "$LOG"' EXIT

rm -rf "$SCRATCH"
swift build --build-tests --scratch-path "$SCRATCH" \
  -Xswiftc -Xfrontend -Xswiftc "-warn-long-expression-type-checking=$LIMIT" >"$LOG" 2>&1
status=$?

# "expression took 412ms to type-check (limit: 300ms)" · "unable to type-check this expression in reasonable time"
SLOW="$(grep -E 'to type-check \(limit|unable to type-check' "$LOG" | sort -u)"
if [ -n "$SLOW" ]; then
  echo "FAIL: expressions slow to type-check (limit ${LIMIT} ms) — split them (e.g. append(contentsOf:)):" >&2
  echo "$SLOW" >&2
  exit 1
fi
if [ "$status" -ne 0 ]; then
  echo "FAIL: build failed (exit $status):" >&2
  tail -n 40 "$LOG" >&2
  exit "$status"
fi
echo "ok:   no expression over ${LIMIT} ms to type-check"
