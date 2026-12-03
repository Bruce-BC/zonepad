#!/bin/bash
# Usage: scripts/gen-support.sh [--check | --lenient] [repo-root]
# spec §26.6 (Task 6d): the donation links live in one file, support.json ({"github_sponsors": "", "ko_fi": ""}).
# This writes, from it (each only when its content changes):
#   README.md                            the badge block between <!-- support:begin … --> and <!-- support:end -->
#   docs/public-repo/.github/FUNDING.yml  github: / ko_fi: for the public repository's Sponsor button
# The app reads its bundled copy of support.json (scripts/build-app.sh copies it after running this in --lenient).
# Values: https://github.com/sponsors/<name> · https://ko-fi.com/<name>, normalised first like the app does
# (spaces trimmed, scheme and host lower case, `www.` dropped, query and fragment dropped; <name> keeps its case).
# An empty value leaves that badge / line out.
# Modes:
#   (default)  strict: a wrong value or broken README markers = exit 2, nothing written (local use, tests)
#   --check    strict, writes nothing; exit 1 when either file differs from what support.json gives
#   --lenient  never fails (build-app.sh, CI): a wrong value is hidden with a warning, a README without exactly one
#              begin … end marker pair is left untouched with a warning, an unreadable support.json writes nothing
set -euo pipefail
MODE=strict
case "${1:-}" in
  --check) MODE=check; shift ;;
  --lenient) MODE=lenient; shift ;;
esac
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
JSON="$ROOT/support.json"
README="$ROOT/README.md"
FUNDING="$ROOT/docs/public-repo/.github/FUNDING.yml"

warn() { echo "gen-support: warning: $*" >&2; }
# a problem: stops strict / check runs; in --lenient a warning (the caller then hides or skips what it concerns)
problem() {
  if [ "$MODE" = lenient ]; then warn "$*"; return 0; fi
  echo "gen-support: $*" >&2; exit 2
}

if [ ! -f "$JSON" ] || ! plutil -convert json -o /dev/null "$JSON" 2>/dev/null; then
  problem "support.json missing or not valid JSON — nothing written"; exit 0
fi

# key → its string value ('' when the key is absent or, in --lenient, not a string)
value() {
  local type
  if ! type="$(plutil -type "$1" "$JSON" 2>/dev/null)"; then echo ""; return; fi
  if [ "$type" != string ]; then problem "$1 must be a string (got $type) — hidden"; echo ""; return; fi
  plutil -extract "$1" raw -o - "$JSON"
}
# the app's normalising (SupportLinks.normalised): trim; scheme + host lower case; no www.; no query / fragment
normalise() {
  local v="$1"
  v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"
  v="${v%%#*}"; v="${v%%\?*}"
  if [[ "$v" =~ ^([A-Za-z][A-Za-z0-9+.-]*)://([^/]*)(.*)$ ]]; then
    local scheme host rest
    scheme="$(printf '%s' "${BASH_REMATCH[1]}" | tr '[:upper:]' '[:lower:]')"
    host="$(printf '%s' "${BASH_REMATCH[2]}" | tr '[:upper:]' '[:lower:]')"
    rest="${BASH_REMATCH[3]}"
    host="${host#www.}"
    v="$scheme://$host$rest"
  fi
  printf '%s' "$v"
}
# key value base pattern → the canonical address (no trailing slash), '' for empty or (lenient) wrong
check() {
  local key="$1" raw="$2" base="$3" re="$4" v
  v="$(normalise "$raw")"
  [ -z "$v" ] && { echo ""; return; }
  if [[ ! "$v" =~ $re ]]; then problem "$key is not a ${base}<name> address: '$raw' — hidden"; echo ""; return; fi
  local canonical="${base}${BASH_REMATCH[1]}"
  [ "$canonical" != "$raw" ] && warn "$key read as $canonical — write it that way in support.json"
  echo "$canonical"
}
RAW_SPONSORS="$(value github_sponsors)"  # own assignments: a failure inside an argument would not stop set -e
RAW_KOFI="$(value ko_fi)"
SPONSORS="$(check github_sponsors "$RAW_SPONSORS" "https://github.com/sponsors/" \
  '^https://github\.com/sponsors/([A-Za-z0-9][A-Za-z0-9-]{0,38})/?$')"
KOFI="$(check ko_fi "$RAW_KOFI" "https://ko-fi.com/" '^https://ko-fi\.com/([A-Za-z0-9_]{1,64})/?$')"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# README: only with exactly one begin line and one end line, begin first — anything else is left as it is
README_OK=0
if [ -f "$README" ]; then
  begins="$(grep -n '^<!-- support:begin' "$README" | cut -d: -f1 || true)"
  ends="$(grep -n '^<!-- support:end -->' "$README" | cut -d: -f1 || true)"
  if [ "$(printf '%s' "$begins" | grep -c .)" = 1 ] && [ "$(printf '%s' "$ends" | grep -c .)" = 1 ] && [ "$begins" -lt "$ends" ]; then
    README_OK=1
  else
    problem "README.md needs exactly one <!-- support:begin … --> line before one <!-- support:end --> line — README left as it is"
  fi
else
  problem "missing $README — README left as it is"
fi
if [ "$README_OK" = 1 ]; then
  {
    echo '<!-- support:begin — generated from support.json by scripts/gen-support.sh; edit support.json, not this block -->'
    [ -n "$SPONSORS" ] && echo "[![Sponsor on GitHub](https://img.shields.io/badge/Sponsor-GitHub-ea4aaa?logo=githubsponsors&logoColor=white)]($SPONSORS)"
    [ -n "$KOFI" ] && echo "[![Buy me a coffee on Ko-fi](https://img.shields.io/badge/Ko--fi-Buy%20me%20a%20coffee-ff5e5b?logo=kofi&logoColor=white)]($KOFI)"
    echo '<!-- support:end -->'
  } > "$TMP/block"
  awk -v block="$TMP/block" '
    /^<!-- support:begin/ { while ((getline line < block) > 0) print line; skip = 1; next }
    /^<!-- support:end -->/ { skip = 0; next }
    !skip { print }
  ' "$README" > "$TMP/README.md"
fi
{
  echo '# generated from support.json by scripts/gen-support.sh — copy into the public repository as .github/FUNDING.yml (spec §26.6, docs/ops/public-repo.md)'
  echo '# an empty support.json value is left out; with none, GitHub shows no Sponsor button'
  [ -n "$SPONSORS" ] && echo "github: ${SPONSORS##*/}"
  [ -n "$KOFI" ] && echo "ko_fi: ${KOFI##*/}"
  true
} > "$TMP/FUNDING.yml"

if [ "$MODE" = check ]; then
  stale=0
  cmp -s "$TMP/README.md" "$README" || { echo "stale: README.md support block" >&2; stale=1; }
  cmp -s "$TMP/FUNDING.yml" "$FUNDING" 2>/dev/null || { echo "stale: docs/public-repo/.github/FUNDING.yml" >&2; stale=1; }
  [ "$stale" = 0 ] && echo "support links: up to date"
  exit "$stale"
fi
# write only what changed (another session editing README between read and write keeps its edit when nothing differs)
if [ "$README_OK" = 1 ] && ! cmp -s "$TMP/README.md" "$README"; then cp "$TMP/README.md" "$README"; fi
if ! cmp -s "$TMP/FUNDING.yml" "$FUNDING" 2>/dev/null; then
  mkdir -p "$(dirname "$FUNDING")"
  cp "$TMP/FUNDING.yml" "$FUNDING"
fi
echo "support links: github_sponsors=${SPONSORS:-<empty: hidden>} ko_fi=${KOFI:-<empty: hidden>}"
