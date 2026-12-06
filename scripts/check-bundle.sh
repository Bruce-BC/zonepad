#!/bin/bash
# Usage: scripts/check-bundle.sh [path/to/Zonepad.app]  (default dist/Zonepad.app)
# Checks Info.plist keys, executable bit, signature, `--help`, and version keys == `--version`. Never launches the app (arguments are given).
set -u
APP="${1:-dist/Zonepad.app}"
PLIST="$APP/Contents/Info.plist"
EXE="$APP/Contents/MacOS/zonepad"
fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }
ok() { echo "ok:   $*"; }

[ -d "$APP" ] || { echo "FAIL: bundle not found: $APP" >&2; exit 1; }
[ -f "$PLIST" ] || { echo "FAIL: missing $PLIST" >&2; exit 1; }

expect() { # key value
  local got
  got=$(/usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null) || got="<missing>"
  if [ "$got" = "$2" ]; then ok "$1 = $2"; else bad "$1 expected '$2' got '$got'"; fi
}
expect CFBundleIdentifier dev.zonepad.Zonepad
expect CFBundleExecutable zonepad
expect LSUIElement true
expect LSMinimumSystemVersion 14.0
# build stamp (spec §16.6b) present and non-empty
if C=$(/usr/libexec/PlistBuddy -c 'Print :ZonepadBuildCommit' "$PLIST" 2>/dev/null) && [ -n "$C" ]; then ok "ZonepadBuildCommit = $C"; else bad "ZonepadBuildCommit missing"; fi

# spec §29: Finder's copyright line and the bundled third-party notices
if C=$(/usr/libexec/PlistBuddy -c 'Print :NSHumanReadableCopyright' "$PLIST" 2>/dev/null) && [[ "$C" == "Copyright © "*" Bruce Kang. All rights reserved." ]] && [[ "$C" != *@* ]]; then
  ok "NSHumanReadableCopyright = $C"
else bad "NSHumanReadableCopyright missing or not the Bruce Kang line"; fi
NT="$APP/Contents/Resources/ThirdPartyNotices.txt"
if [ -s "$NT" ] && grep -q '^== TOMLDecoder ' "$NT"; then ok "ThirdPartyNotices.txt present"; else bad "Contents/Resources/ThirdPartyNotices.txt missing or without TOMLDecoder"; fi

# spec §19.4 ZP-61: the app icon (Finder, Dock, Spotlight) — without it macOS shows the blank placeholder icon
expect CFBundleIconFile AppIcon
ICNS="$APP/Contents/Resources/AppIcon.icns"
if [ -s "$ICNS" ] && W=$(sips -g pixelWidth "$ICNS" 2>/dev/null | awk '/pixelWidth/ {print $2}') && [ "${W:-0}" -ge 512 ]; then
  ok "AppIcon.icns present (${W} px)"
else bad "Contents/Resources/AppIcon.icns missing or not an icon of at least 512 px"; fi
if [ -f Resources/AppIcon.icns ] && [ -f "$ICNS" ] && ! cmp -s Resources/AppIcon.icns "$ICNS"; then bad "bundled AppIcon.icns differs from Resources/AppIcon.icns (rebuild)"; fi

# spec §26.6: the donation links travel in the bundle's copy of support.json
SJ="$APP/Contents/Resources/support.json"
if [ -f "$SJ" ] && plutil -convert json -o /dev/null "$SJ" 2>/dev/null; then ok "support.json present"; else bad "Contents/Resources/support.json missing or not JSON"; fi
if [ -f support.json ] && [ -f "$SJ" ] && ! cmp -s support.json "$SJ"; then bad "bundled support.json differs from ./support.json (rebuild)"; fi
if [ -x "$EXE" ]; then ok "executable bit"; else bad "Contents/MacOS/zonepad is not executable"; fi
if codesign --verify --strict "$APP" 2>/dev/null; then ok "codesign --verify"; else bad "codesign --verify failed"; fi
if [ -x "$EXE" ] && "$EXE" --help >/dev/null 2>&1; then ok "zonepad --help exit 0"; else bad "zonepad --help failed"; fi
# the bundle's version keys must match what the binary reports
if [ -x "$EXE" ] && VERSION=$("$EXE" --version 2>/dev/null | head -1) && [ -n "$VERSION" ]; then
  expect CFBundleShortVersionString "$VERSION"
  expect CFBundleVersion "$VERSION"
else
  bad "zonepad --version failed"
fi
# spec §29.2: the second line of --version is the short copyright line
if [ -x "$EXE" ] && L2=$("$EXE" --version 2>/dev/null | sed -n 2p) && [[ "$L2" == "© "*" Bruce Kang" ]]; then ok "--version line 2 = $L2"; else bad "zonepad --version line 2 is not the short copyright line"; fi
exit $fail
