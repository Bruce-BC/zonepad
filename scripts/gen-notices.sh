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
  while plutil -extract "pins.$i.identity" raw -o /dev/null Package.resolved 2>/dev/null; do
    loc="$(plutil -extract "pins.$i.location" raw -o - Package.resolved)"
    ver="$(plutil -extract "pins.$i.state.version" raw -o - Package.resolved 2>/dev/null || plutil -extract "pins.$i.state.revision" raw -o - Package.resolved)"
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
  echo "stale: $OUT" >&2; exit 1
fi
cmp -s "$TMP" "$OUT" 2>/dev/null || cp "$TMP" "$OUT"
echo "notices: $OUT"
