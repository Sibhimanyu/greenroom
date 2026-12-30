#!/bin/bash
# Proves a room's recording with no device: the app's own recorder, mixer, voice files, program picture and
# crash recovery, on made-up pictures and sound, writing real files that are read back (scripts/rooms-record/).
# Links against the Debug build, so build first (scripts/check.sh). No camera, microphone, call or window.
# Usage: scripts/rooms-record-check.sh            the quick cases (under 2 minutes)
#        scripts/rooms-record-check.sh all        with the 60 s take and the 2-hour take
#        scripts/rooms-record-check.sh <case> ...  host guests mute phone-before phone-middle phone-nosound
#                                                  pause twice changes changes-mixed disk crash hours
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
DD="${DERIVED_DATA:-$ROOT/.build/DerivedData}"
PRODUCTS="$DD/Build/Products/Debug"
APP="$PRODUCTS/Greenroom Rooms.app/Contents"
DYLIB="$APP/MacOS/Greenroom Rooms.debug.dylib"
WORK="$ROOT/.build/tmp/record-proof"
[ -f "$DYLIB" ] || { echo "No Debug build at $DD. Run scripts/check.sh first."; exit 2; }
trap 'rm -rf "$WORK"' EXIT
rm -rf "$WORK"; mkdir -p "$WORK/bin/MacOS"
ln -s "$APP/Frameworks" "$WORK/bin/Frameworks"
BIN="$WORK/bin/MacOS/record-proof"
# A copy, so another build in the middle of a run changes nothing.
cp "$DYLIB" "$WORK/bin/MacOS/"; DYLIB="$WORK/bin/MacOS/Greenroom Rooms.debug.dylib"
codesign -v "$DYLIB" 2>/dev/null || codesign -s - -f "$DYLIB" 2>/dev/null
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -D DEBUG -Onone \
  -I "$PRODUCTS" -F "$PRODUCTS" -F "$PRODUCTS/PackageFrameworks" -F "$ROOT/Vendor/ZoomSDK" -F "$DD/SourcePackages/artifacts/webrtc/WebRTC/WebRTC.xcframework/macos-x86_64_arm64" -F "$DD/SourcePackages/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64" \
  scripts/rooms-record/main.swift "$DYLIB" \
  -Xlinker -rpath -Xlinker "$WORK/bin/MacOS" -Xlinker -rpath -Xlinker "$APP/Frameworks" \
  -o "$BIN" 2> "$WORK/compile.log" || { grep error: "$WORK/compile.log" | head -30; exit 2; }

QUICK="guests mute phone-before phone-middle phone-nosound pause twice changes changes-mixed disk crash"
case "${1:-}" in "") cases="$QUICK" ;; all) cases="host $QUICK hours" ;; *) cases="$*" ;; esac
failed=""
for c in $cases; do
  echo "== $c"
  dir="$WORK/$c"
  if [ "$c" = crash ]; then
    "$BIN" "$dir" crash-record > "$WORK/crash.log" 2>&1 &
    pid=$!
    sleep 9
    kill -9 "$pid" 2>/dev/null || { echo "    FAIL the recording process ended by itself"; tail -5 "$WORK/crash.log"; }
    wait "$pid" 2>/dev/null
    "$BIN" "$dir" crash-recover || failed="$failed $c"
  else
    "$BIN" "$dir" "$c" || failed="$failed $c"
  fi
  rm -rf "$dir"
done
[ -z "$failed" ] || { echo "FAILED:$failed"; exit 1; }
echo "RECORD PROOF OK"
