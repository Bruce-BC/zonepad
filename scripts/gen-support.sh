#!/bin/bash
# Usage: scripts/gen-support.sh [--check] [repo-root]
# spec §26.6 (Task 6d): the donation links live in one file, support.json ({"github_sponsors": "", "ko_fi": ""}).
# This writes, from it:
#   README.md                            the badge block between <!-- support:begin … --> and <!-- support:end -->
#   docs/public-repo/.github/FUNDING.yml  github: / ko_fi: for the public repository's Sponsor button
# The app reads its bundled copy of support.json (scripts/build-app.sh copies it and runs this script first).
# An empty value leaves that badge / line out. A value that is not https://github.com/sponsors/<name> or
# https://ko-fi.com/<name> is an error and nothing is written (the app hides such a value too: never a broken link).
# --check: write nothing; exit 1 when either file differs from what support.json gives.
set -euo pipefail
CHECK=0
if [ "${1:-}" = "--check" ]; then CHECK=1; shift; fi
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
JSON="$ROOT/support.json"
README="$ROOT/README.md"
FUNDING="$ROOT/docs/public-repo/.github/FUNDING.yml"

die() { echo "gen-support: $*" >&2; exit 2; }
[ -f "$JSON" ] || die "missing $JSON"
plutil -convert json -o /dev/null "$JSON" 2>/dev/null || die "support.json is not valid JSON"
[ -f "$README" ] || die "missing $README"
grep -q '^<!-- support:begin' "$README" && grep -q '^<!-- support:end -->' "$README" \
  || die "README.md has no <!-- support:begin --> … <!-- support:end --> markers"

# key → its string value ('' when the key is absent); not a string = error
value() {
  local type
  if ! type="$(plutil -type "$1" "$JSON" 2>/dev/null)"; then echo ""; return; fi
  [ "$type" = string ] || die "$1 must be a string (got $type)"
  plutil -extract "$1" raw -o - "$JSON"
}
# key value base pattern → the canonical address (no trailing slash), '' for empty; a wrong value = error
check() {
  local key="$1" v="$2" base="$3" re="$4"
  [ -z "$v" ] && { echo ""; return; }
  [[ "$v" =~ $re ]] || die "$key is not a ${base}<name> address: '$v'"
  echo "${base}${BASH_REMATCH[1]}"
}
RAW_SPONSORS="$(value github_sponsors)"  # own assignments: a failure inside an argument would not stop set -e
RAW_KOFI="$(value ko_fi)"
SPONSORS="$(check github_sponsors "$RAW_SPONSORS" "https://github.com/sponsors/" \
  '^https://github\.com/sponsors/([A-Za-z0-9][A-Za-z0-9-]{0,38})/?$')"
KOFI="$(check ko_fi "$RAW_KOFI" "https://ko-fi.com/" '^https://ko-fi\.com/([A-Za-z0-9_]{1,64})/?$')"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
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
{
  echo '# generated from support.json by scripts/gen-support.sh — copy into the public repository as .github/FUNDING.yml (spec §26.6)'
  echo '# an empty support.json value is left out; with none, GitHub shows no Sponsor button'
  [ -n "$SPONSORS" ] && echo "github: ${SPONSORS##*/}"
  [ -n "$KOFI" ] && echo "ko_fi: ${KOFI##*/}"
  true
} > "$TMP/FUNDING.yml"

if [ "$CHECK" = 1 ]; then
  stale=0
  cmp -s "$TMP/README.md" "$README" || { echo "stale: README.md support block" >&2; stale=1; }
  cmp -s "$TMP/FUNDING.yml" "$FUNDING" 2>/dev/null || { echo "stale: docs/public-repo/.github/FUNDING.yml" >&2; stale=1; }
  [ "$stale" = 0 ] && echo "support links: up to date"
  exit "$stale"
fi
mkdir -p "$(dirname "$FUNDING")"
cp "$TMP/README.md" "$README"
cp "$TMP/FUNDING.yml" "$FUNDING"
echo "support links: github_sponsors=${SPONSORS:-<empty: hidden>} ko_fi=${KOFI:-<empty: hidden>}"
