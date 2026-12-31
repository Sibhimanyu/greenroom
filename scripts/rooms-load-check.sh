#!/bin/bash
# Speed and memory of a room on made-up pictures and sound (scripts/rooms-load/main.swift): 1, 5 and 25 guests,
# 10 minutes each, one after another. Links against the Debug build, so build first. No camera, capture, call or
# window. About 1.5 GB of recording at a time, deleted after each run.
# Usage: scripts/rooms-load-check.sh [minutes] [guests ...]
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
DD="${DERIVED_DATA:-$ROOT/.build/DerivedData}"
PRODUCTS="$DD/Build/Products/Debug"
APP="$PRODUCTS/Greenroom Rooms.app/Contents"
DYLIB="$APP/MacOS/Greenroom Rooms.debug.dylib"
WORK="$ROOT/.build/tmp/load-proof.$$"   # its own, so two runs never delete each other
[ -f "$DYLIB" ] || { echo "No Debug build at $DD. Run scripts/check.sh first."; exit 2; }
trap 'rm -rf "$WORK"' EXIT
rm -rf "$WORK"; mkdir -p "$WORK/bin/MacOS"
ln -s "$APP/Frameworks" "$WORK/bin/Frameworks"
BIN="$WORK/bin/MacOS/load-proof"
# A copy, so another build in the middle of a run changes nothing.
cp "$DYLIB" "$WORK/bin/MacOS/"; DYLIB="$WORK/bin/MacOS/Greenroom Rooms.debug.dylib"
codesign -v "$DYLIB" 2>/dev/null || codesign -s - -f "$DYLIB" 2>/dev/null
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -D DEBUG -Onone -Xcc -F"$PRODUCTS" -Xcc -F"$ROOT/Vendor/ZoomSDK" \
  -I "$PRODUCTS" -F "$PRODUCTS" -F "$PRODUCTS/PackageFrameworks" -F "$ROOT/Vendor/ZoomSDK" -F "$DD/SourcePackages/artifacts/webrtc/WebRTC/WebRTC.xcframework/macos-x86_64_arm64" -F "$DD/SourcePackages/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64" \
  scripts/rooms-load/main.swift "$DYLIB" \
  -Xlinker -rpath -Xlinker "$WORK/bin/MacOS" -Xlinker -rpath -Xlinker "$APP/Frameworks" \
  -o "$BIN" 2> "$WORK/compile.log" || { grep error: "$WORK/compile.log" | head -30; exit 2; }


# Each run holds the build lock (.build/tmp/build.lock): it takes the video encoder, which the tests need too, and a
# build would spoil its numbers. At most 10 minutes a run; the lock is free between runs. A memory summary of the run's
# own process is kept in .build/tmp/load-memory-<guests>-<minute>.txt at minutes 1 and 7.
minutes="${1:-9.5}"; shift 2>/dev/null || true
minutes=$(awk -v m="$minutes" 'BEGIN{print (m > 9.5 ? 9.5 : m)}')
LOCK="$ROOT/.build/tmp/build.lock"
for n in ${@:-1 5 25}; do
  free=$(df -g . | awk 'NR==2{print $4}')
  [ "$free" -ge 3 ] || { echo "LOW DISK: ${free} GB"; exit 3; }
  waited=0
  until mkdir "$LOCK" 2>/dev/null; do sleep 10; waited=$((waited + 10)); [ $waited -lt 1800 ] || { echo "LOCK HELD"; exit 4; }; done
  trap 'rmdir "$LOCK" 2>/dev/null; rm -rf "$WORK"' EXIT
  "$BIN" "$WORK/$n" "$n" "$minutes" 2> "$WORK/$n.err" &
  pid=$!
  at=0
  for minute in 1 7; do
    while [ $at -lt $((minute * 60)) ] && kill -0 $pid 2>/dev/null; do sleep 5; at=$((at + 5)); done
    kill -0 $pid 2>/dev/null || break
    { footprint $pid; heap -s -H $pid | head -60; } > "$ROOT/.build/tmp/load-memory-$n-$minute.txt" 2>&1
  done
  # Never past ten minutes: a run that hangs is stopped and said.
  while kill -0 $pid 2>/dev/null && [ $at -lt 600 ]; do sleep 5; at=$((at + 5)); done
  kill -0 $pid 2>/dev/null && { echo "  STOPPED at 10 minutes"; kill -9 $pid; }
  wait $pid || { cp "$WORK/$n.err" "$ROOT/.build/tmp/load-error-$n.txt"; echo "ENDED WITH AN ERROR with $n guests: .build/tmp/load-error-$n.txt"; }
  rmdir "$LOCK" 2>/dev/null
  trap 'rm -rf "$WORK"' EXIT
  rm -rf "$WORK/$n"
done
