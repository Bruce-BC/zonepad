#!/bin/bash
# Zonepad installer (spec §19.8): download the zip with curl, verify SHA-256, replace <dest>/Zonepad.app, open it.
# A file fetched by curl carries no quarantine mark, so no Gatekeeper warning appears and nothing here touches
# any macOS security setting. Run again to update. Any failure leaves the installed app unchanged.
#
# Usage: install.sh [--url <zip-url>] [--sha256 <hex>] [--dest <dir>] [--dry-run] [--no-open]
#   --url     zip location; else env ZONEPAD_ZIP_URL; else DEFAULT_ZIP_URL below
#   --sha256  expected digest; else fetched from <url>.sha256 (`shasum -a 256` format, first field)
#   --dest    install folder; default /Applications if writable, else ~/Applications
#   --dry-run print the plan and change nothing   --no-open  do not launch after installing
set -euo pipefail

# EDIT HERE: public download location of Zonepad.zip (not decided yet; empty = --url or ZONEPAD_ZIP_URL required)
DEFAULT_ZIP_URL=""

URL=""; SHA=""; DEST=""; DRY=0; OPEN=1
die() { echo "install.sh: $*" >&2; exit 1; }
while [ $# -gt 0 ]; do
  case "$1" in
    --url) [ $# -ge 2 ] || die "--url needs a value"; URL="$2"; shift 2 ;;
    --sha256) [ $# -ge 2 ] || die "--sha256 needs a value"; SHA="$2"; shift 2 ;;
    --dest) [ $# -ge 2 ] || die "--dest needs a value"; DEST="$2"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --no-open) OPEN=0; shift ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
done

[ -n "$URL" ] || URL="${ZONEPAD_ZIP_URL:-}"
[ -n "$URL" ] || URL="$DEFAULT_ZIP_URL"
[ -n "$URL" ] || die "no zip URL: pass --url <zip-url> or set ZONEPAD_ZIP_URL (nothing was changed)"
if [ -z "$DEST" ]; then
  if [ -w /Applications ]; then DEST=/Applications; else DEST="$HOME/Applications"; fi
fi
# shellcheck disable=SC2088
case "$DEST" in "~") DEST="$HOME" ;; "~/"*) DEST="$HOME/${DEST#\~/}" ;; esac
APP="$DEST/Zonepad.app"

echo "Zonepad install plan:"
echo "  download  $URL"
echo "  verify    SHA-256 ${SHA:-from $URL.sha256}"
echo "  quit      a running Zonepad whose executable is inside $APP (its own quit, then SIGTERM, then SIGKILL if it hangs)"
echo "  replace   $APP (the old copy is restored if anything fails)"
[ $OPEN -eq 1 ] && echo "  open      $APP" || echo "  open      (skipped: --no-open)"
if [ $DRY -eq 1 ]; then echo "dry run: nothing was changed"; exit 0; fi

TMP="$(mktemp -d)"
NEW=""; OLD=""
cleanup() { rm -rf "$TMP"; [ -n "$NEW" ] && rm -rf "$NEW"; return 0; }
trap cleanup EXIT

curl -fsSL "$URL" -o "$TMP/Zonepad.zip" || die "download failed: $URL"
if [ -z "$SHA" ]; then
  curl -fsSL "$URL.sha256" -o "$TMP/zip.sha256" || die "checksum download failed: $URL.sha256"
  SHA="$(awk '{print $1; exit}' "$TMP/zip.sha256")"
fi
SHA="$(printf '%s' "$SHA" | tr 'A-F' 'a-f')"
case "$SHA" in *[!0-9a-f]*|"") die "expected checksum is not a hex digest" ;; esac
[ "${#SHA}" -eq 64 ] || die "expected checksum is not 64 hex characters"
ACTUAL="$(shasum -a 256 "$TMP/Zonepad.zip" | awk '{print $1}')"
[ "$ACTUAL" = "$SHA" ] || die "SHA-256 mismatch (expected $SHA, got $ACTUAL); nothing was changed"
echo "checksum ok"

mkdir "$TMP/x"
ditto -x -k "$TMP/Zonepad.zip" "$TMP/x" || die "could not unpack the zip"
[ -d "$TMP/x/Zonepad.app" ] && [ -x "$TMP/x/Zonepad.app/Contents/MacOS/Zonepad" ] || die "zip does not contain Zonepad.app"

mkdir -p "$DEST" || die "cannot create $DEST"
[ -w "$DEST" ] || die "$DEST is not writable (try --dest ~/Applications)"
NEW="$DEST/.Zonepad.new.$$"
ditto "$TMP/x/Zonepad.app" "$NEW" || die "could not stage the new app in $DEST"

# quit only a Zonepad that runs from inside this very app bundle (never match by name or bundle id alone)
running_pids() {
  ps -axo pid=,comm= | awk -v pre="$APP/Contents/MacOS/" '
    { pid=$1; sub(/^[ \t]*[0-9]+[ \t]+/, ""); if (index($0, pre) == 1) print pid }'
}
wait_quit() { for _ in $(seq 1 50); do [ -z "$(running_pids)" ] && return 0; sleep 0.1; done; return 1; }
PIDS="$(running_pids)"
if [ -n "$PIDS" ]; then
  echo "quitting the running Zonepad"
  # spec §21.3: its own `quit` first — the normal quit removes the run marker, so the new app reports no false
  # abnormal exit (ZE901); SIGTERM only as the fallback (apps from fix round 2 on also quit normally on SIGTERM)
  OLD_EXE="$APP/Contents/MacOS/zonepad"; [ -x "$OLD_EXE" ] || OLD_EXE="$APP/Contents/MacOS/Zonepad"
  "$OLD_EXE" quit >/dev/null 2>&1 || true
  if ! wait_quit; then
    # shellcheck disable=SC2086
    kill -TERM $(running_pids) 2>/dev/null || true
    if ! wait_quit; then
      # review M1: a hung app answers neither quit nor SIGTERM (handled on its main thread) — SIGKILL, only to the
      # pids whose executable is inside $APP; its run marker stays, so its next launch reports ZE901 (a real hang)
      KILLED="$(running_pids | tr '\n' ' ')"
      echo "the running Zonepad did not answer quit or SIGTERM; sending SIGKILL to pid(s) $KILLED(inside $APP only)"
      # shellcheck disable=SC2086
      kill -KILL $(running_pids) 2>/dev/null || true
      wait_quit || die "the running Zonepad did not quit even after SIGKILL; nothing was changed"
    fi
  fi
fi

if [ -e "$APP" ]; then
  OLD="$DEST/.Zonepad.old.$$"
  mv "$APP" "$OLD" || die "could not move the old app aside"
fi
restore() { rm -rf "$APP"; [ -n "$OLD" ] && mv "$OLD" "$APP"; return 0; }
if ! mv "$NEW" "$APP"; then restore; die "could not put the new app in place; old app restored"; fi
NEW=""
if [ -n "${ZONEPAD_INSTALL_FAIL_AFTER_SWAP:-}" ]; then restore; die "simulated failure after swap; old app restored"; fi
[ -z "$OLD" ] || rm -rf "$OLD"
echo "installed: $APP"

if [ $OPEN -eq 1 ]; then open "$APP" || echo "installed, but could not open it; open $APP yourself"; fi
