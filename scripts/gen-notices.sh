#!/bin/bash
# Usage: scripts/gen-notices.sh [--check]
# spec §29.3 (ZP-107): Resources/ThirdPartyNotices.txt from Package.resolved + the package checkouts' licence files —
# for each package: name, version, repository address, and the full licence text. The result is committed; CI does not
# generate it (a test compares the package names with Package.resolved). Run it after a dependency changes.
#   (default)  writes Resources/ThirdPartyNotices.txt when its content changes
#   --check    writes nothing; exit 1 when the file differs, 3 when a checkout is missing (nothing to compare against)
set -euo pipefail
cd "$(dirname "$0")/.."
MODE=write; [ "${1:-}" = "--check" ] && MODE=check
OUT=Resources/ThirdPartyNotices.txt
TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT
{
  echo "zonepad includes the third-party software below. Each package is listed with its licence."
  i=0
  # macOS 15's plutil prints "Could not extract value" on stdout, not stderr (CI run 47070143991): send both away
  while plutil -extract "pins.$i.identity" raw -o /dev/null Package.resolved >/dev/null 2>&1; do
    loc="$(plutil -extract "pins.$i.location" raw -o - Package.resolved)"
    ver="$(plutil -extract "pins.$i.state.version" raw -o - Package.resolved 2>/dev/null)" || ver="$(plutil -extract "pins.$i.state.revision" raw -o - Package.resolved)"
    name="$(basename "$loc")"; name="${name%.git}"
    dir="$(find .build/checkouts -mindepth 1 -maxdepth 1 -type d -iname "$name" | head -1)"
    lic="$([ -n "$dir" ] && find "$dir" -maxdepth 1 -type f -iname 'LICENSE*' | sort | head -1 || true)"
    if [ -z "$lic" ]; then echo "gen-notices: no licence file for $name under .build/checkouts (run swift package resolve)" >&2; exit 3; fi
    echo; echo "== $name $ver =="; echo "Repository: ${loc%.git}"; echo
    cat "$lic"; echo
    i=$((i+1))
  done
} > "$TMP"
if [ "$MODE" = check ]; then
  cmp -s "$TMP" "$OUT" && { echo "notices: up to date"; exit 0; }
  echo "stale: $OUT" >&2
  # evidence for a mismatch seen only on CI (run 47069599541): what the generator made vs the committed file
  echo "generated $(wc -c < "$TMP") bytes, committed $(wc -c < "$OUT") bytes; diff (committed → generated):" >&2
  diff -u "$OUT" "$TMP" | head -40 >&2 || true
  exit 1
fi
cmp -s "$TMP" "$OUT" 2>/dev/null || cp "$TMP" "$OUT"
echo "notices: $OUT"
