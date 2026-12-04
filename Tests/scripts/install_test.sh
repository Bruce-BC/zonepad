#!/bin/bash
# shellcheck disable=SC2016,SC2164,SC2034
# Tests scripts/install.sh with file:// URLs and temp destinations only (never /Applications).
# Usage: bash Tests/scripts/install_test.sh
set -uo pipefail
cd "$(dirname "$0")/../.."
INSTALL="$PWD/scripts/install.sh"
PACKAGE="$PWD/scripts/package-zip.sh"
WORK="$(mktemp -d)"
trap 'kill ${SLEEPER:-0} ${RUNNING:-0} 2>/dev/null; rm -rf "$WORK"' EXIT
FAILS=0
ok()   { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; FAILS=$((FAILS+1)); }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }

# fixture app (a plain script as the executable) and its zip
mkapp() { # <dir> <marker>
  mkdir -p "$1/Zonepad.app/Contents/MacOS"
  printf '#!/bin/sh\necho %s\n' "$2" > "$1/Zonepad.app/Contents/MacOS/Zonepad"; chmod +x "$1/Zonepad.app/Contents/MacOS/Zonepad"
  cat > "$1/Zonepad.app/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>9.9.9</string></dict></plist>
PL
}
mkapp "$WORK/src" NEW
"$PACKAGE" "$WORK/src/Zonepad.app" "$WORK/out" >/dev/null || { fail "package-zip.sh runs"; }
ZIP="$WORK/out/Zonepad-9.9.9.zip"
check "package-zip makes zip" '[ -f "$ZIP" ]'
check "package-zip makes .sha256 (shasum format)" '[ "$(cut -d" " -f1 "$ZIP.sha256")" = "$(shasum -a 256 "$ZIP" | cut -d" " -f1)" ] && grep -q "  Zonepad-9.9.9.zip$" "$ZIP.sha256"'
URL="file://$ZIP"

# 1. install with fetched .sha256, existing app replaced
D1="$WORK/d1"; mkdir -p "$D1"; mkapp "$D1" OLD
"$INSTALL" --url "$URL" --dest "$D1" --no-open >"$WORK/o1" 2>&1; rc=$?
check "install ok exit 0" '[ $rc -eq 0 ]'
check "app replaced with new" '[ "$("$D1/Zonepad.app/Contents/MacOS/Zonepad")" = NEW ]'
check "no leftovers in dest" '[ "$(ls -A "$D1")" = "Zonepad.app" ]'

# 2. explicit --sha256, fresh dest
D2="$WORK/d2"; mkdir -p "$D2"
"$INSTALL" --url "$URL" --sha256 "$(cut -d' ' -f1 "$ZIP.sha256")" --dest "$D2" --no-open >/dev/null 2>&1
check "explicit sha256 installs" '[ -x "$D2/Zonepad.app/Contents/MacOS/Zonepad" ]'

# 3. checksum mismatch leaves dest untouched
D3="$WORK/d3"; mkdir -p "$D3"; mkapp "$D3" OLD
"$INSTALL" --url "$URL" --sha256 0000000000000000000000000000000000000000000000000000000000000000 --dest "$D3" --no-open >"$WORK/o3" 2>&1; rc=$?
check "mismatch exits non-zero" '[ $rc -ne 0 ]'
check "mismatch leaves old app" '[ "$("$D3/Zonepad.app/Contents/MacOS/Zonepad")" = OLD ] && [ "$(ls -A "$D3")" = "Zonepad.app" ]'

# 4. dry-run writes nothing
D4="$WORK/d4"; mkdir -p "$D4"
"$INSTALL" --url "$URL" --dest "$D4" --dry-run >"$WORK/o4" 2>&1; rc=$?
check "dry-run exit 0" '[ $rc -eq 0 ]'
check "dry-run writes nothing" '[ -z "$(ls -A "$D4")" ]'
check "dry-run prints plan" 'grep -q "$D4" "$WORK/o4"'

# 5. no URL anywhere -> clear error, no change
D5="$WORK/d5"; mkdir -p "$D5"
env -u ZONEPAD_ZIP_URL "$INSTALL" --dest "$D5" --no-open >"$WORK/o5" 2>&1; rc=$?
check "no url: non-zero + message" '[ $rc -ne 0 ] && grep -qi "url" "$WORK/o5" && [ -z "$(ls -A "$D5")" ]'
# env var is used when --url is absent
ZONEPAD_ZIP_URL="$URL" "$INSTALL" --dest "$D5" --no-open >/dev/null 2>&1
check "env ZONEPAD_ZIP_URL used" '[ -x "$D5/Zonepad.app/Contents/MacOS/Zonepad" ]'

# 6. bad zip (no Zonepad.app) with valid checksum -> untouched
mkdir -p "$WORK/bad/x"; echo hi > "$WORK/bad/x/f"; (cd "$WORK/bad" && ditto -c -k --keepParent x bad.zip && shasum -a 256 bad.zip > bad.zip.sha256)
D6="$WORK/d6"; mkdir -p "$D6"; mkapp "$D6" OLD
"$INSTALL" --url "file://$WORK/bad/bad.zip" --dest "$D6" --no-open >/dev/null 2>&1; rc=$?
check "zip without app fails, dest untouched" '[ $rc -ne 0 ] && [ "$("$D6/Zonepad.app/Contents/MacOS/Zonepad")" = OLD ] && [ "$(ls -A "$D6")" = "Zonepad.app" ]'

# 7. running process inside dest is quit; unrelated process is not
D7="$WORK/d7"; mkdir -p "$D7/Zonepad.app/Contents/MacOS"; cp /bin/sleep "$D7/Zonepad.app/Contents/MacOS/Zonepad"
"$D7/Zonepad.app/Contents/MacOS/Zonepad" 300 & RUNNING=$!
cp /bin/sleep "$WORK/other-sleep"; "$WORK/other-sleep" 300 & SLEEPER=$!
sleep 0.3
"$INSTALL" --url "$URL" --dest "$D7" --no-open >/dev/null 2>&1
check "running Zonepad inside dest quit" '! kill -0 $RUNNING 2>/dev/null'
check "unrelated process untouched" 'kill -0 $SLEEPER 2>/dev/null'
check "replaced after quit" '[ "$("$D7/Zonepad.app/Contents/MacOS/Zonepad")" = NEW ]'

# 7b. (spec §21.3, Task 9 fix round 2) a running app is quit through its own `quit` first, so it quits normally
# and removes its run marker; SIGTERM is only the fallback. The fake app (C) writes a marker while it runs: `quit`
# (the socket path's stand-in) removes it and exits; plain SIGTERM kills it and leaves the marker (old AppKit app).
D7B="$WORK/d7b"; mkdir -p "$D7B/Zonepad.app/Contents/MacOS"
cat > "$WORK/fakeapp.c" <<'C'
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static char marker[1024], pidfile[1024];
static void normal_quit(int s) { (void)s; unlink(marker); _exit(0); }
int main(int argc, char **argv) {
  const char *dir = getenv("FAKE_ZP_DIR");
  if (!dir) return 3;
  snprintf(marker, sizeof marker, "%s/running.json", dir);
  snprintf(pidfile, sizeof pidfile, "%s/pid", dir);
  if (argc > 1 && strcmp(argv[1], "quit") == 0) {
    FILE *f = fopen(pidfile, "r"); int pid = 0;
    if (!f || fscanf(f, "%d", &pid) != 1) return 2;
    fclose(f);
    return kill(pid, SIGUSR1) == 0 ? 0 : 2;
  }
  if (argc > 1 && strcmp(argv[1], "serve") == 0) {
    signal(SIGUSR1, normal_quit);  /* before the marker: the test signals as soon as it sees the marker */
    FILE *f = fopen(pidfile, "w"); fprintf(f, "%d\n", getpid()); fclose(f);
    f = fopen(marker, "w"); fputs("{}", f); fclose(f);
    for (;;) pause();
  }
  if (argc > 1 && strcmp(argv[1], "hang") == 0) {  /* a hung app: neither quit nor SIGTERM ends it */
    signal(SIGUSR1, SIG_IGN); signal(SIGTERM, SIG_IGN);  /* before the marker (CI 925b90b: SIGTERM won the race) */
    FILE *f = fopen(pidfile, "w"); fprintf(f, "%d\n", getpid()); fclose(f);
    f = fopen(marker, "w"); fputs("{}", f); fclose(f);
    for (;;) pause();
  }
  return 0;
}
C
if cc -o "$D7B/Zonepad.app/Contents/MacOS/Zonepad" "$WORK/fakeapp.c" 2>"$WORK/cc.err"; then
  export FAKE_ZP_DIR="$WORK/fz"; mkdir -p "$FAKE_ZP_DIR"
  "$D7B/Zonepad.app/Contents/MacOS/Zonepad" serve & RUNNING=$!
  for _ in $(seq 1 30); do [ -f "$FAKE_ZP_DIR/running.json" ] && break; sleep 0.1; done
  check "fake app running with its marker" '[ -f "$FAKE_ZP_DIR/running.json" ]'
  "$INSTALL" --url "$URL" --dest "$D7B" --no-open >"$WORK/o7b" 2>&1; rc=$?
  check "replace of a running app exits 0" '[ $rc -eq 0 ]'
  check "running app quit normally: no marker left" '[ ! -f "$FAKE_ZP_DIR/running.json" ] && ! kill -0 $RUNNING 2>/dev/null'
  check "replaced after the normal quit" '[ "$("$D7B/Zonepad.app/Contents/MacOS/Zonepad")" = NEW ]'
  unset FAKE_ZP_DIR

  # 7c. (Task 9 fix round 3, review M1) a hung app answers neither quit nor SIGTERM: after both time out the
  # installer sends SIGKILL — only to the pid inside the app bundle (a hung look-alike elsewhere stays) — and says so
  D7C="$WORK/d7c"; mkdir -p "$D7C/Zonepad.app/Contents/MacOS"
  cp "$WORK/fakeapp.c" "$WORK/fakeapp7c.c"
  cc -o "$D7C/Zonepad.app/Contents/MacOS/Zonepad" "$WORK/fakeapp7c.c" 2>/dev/null
  cp "$D7C/Zonepad.app/Contents/MacOS/Zonepad" "$WORK/Zonepad-elsewhere"
  export FAKE_ZP_DIR="$WORK/fz7c"; mkdir -p "$FAKE_ZP_DIR" "$WORK/fz7c-other"
  FAKE_ZP_DIR="$WORK/fz7c-other" "$WORK/Zonepad-elsewhere" hang & OTHER=$!
  "$D7C/Zonepad.app/Contents/MacOS/Zonepad" hang & RUNNING=$!
  for _ in $(seq 1 30); do [ -f "$FAKE_ZP_DIR/running.json" ] && break; sleep 0.1; done
  kill -TERM $RUNNING 2>/dev/null; sleep 0.2
  check "hung fake app ignores SIGTERM" 'kill -0 $RUNNING 2>/dev/null'
  "$INSTALL" --url "$URL" --dest "$D7C" --no-open >"$WORK/o7c" 2>&1; rc=$?
  check "replace of a hung app exits 0" '[ $rc -eq 0 ]'
  check "hung app gone after SIGKILL" '! kill -0 $RUNNING 2>/dev/null'
  check "output names the SIGKILL and its pid" 'grep -q "sending SIGKILL to pid(s) $RUNNING" "$WORK/o7c"'
  check "hung look-alike outside the bundle untouched" 'kill -0 $OTHER 2>/dev/null'
  check "replaced after SIGKILL" '[ "$("$D7C/Zonepad.app/Contents/MacOS/Zonepad")" = NEW ]'
  kill -KILL $OTHER $RUNNING 2>/dev/null; wait $OTHER $RUNNING 2>/dev/null  # never hang the test run
  unset FAKE_ZP_DIR
else
  fail "cc builds the fake app ($(cat "$WORK/cc.err"))"
fi

# 8. failure during replace restores the old app
D8="$WORK/d8"; mkdir -p "$D8"; mkapp "$D8" OLD
ZONEPAD_INSTALL_FAIL_AFTER_SWAP=1 "$INSTALL" --url "$URL" --dest "$D8" --no-open >/dev/null 2>&1; rc=$?
check "failed replace restores old" '[ $rc -ne 0 ] && [ "$("$D8/Zonepad.app/Contents/MacOS/Zonepad")" = OLD ] && [ "$(ls -A "$D8")" = "Zonepad.app" ]'

# 9. forbidden text
check "install.sh has no xattr/spctl/sudo" '! grep -Eiq "xattr|spctl|sudo" "$INSTALL"'
check "bash -n" 'bash -n "$INSTALL" && bash -n "$PACKAGE" && bash -n "$PWD/scripts/install-local.sh"'
# install-local.sh is not run here (it replaces the real ~/Applications app): its SIGKILL fallback (review M1) must
# take the pids whose executable is inside $DEST only, never `pkill zonepad`
check "install-local SIGKILL only inside DEST" 'grep -q "kill -KILL \$PIDS" scripts/install-local.sh && ! grep -Eq "pkill|killall" scripts/install-local.sh'

echo; [ $FAILS -eq 0 ] && echo "ALL PASS" || { echo "$FAILS FAILED"; exit 1; }
