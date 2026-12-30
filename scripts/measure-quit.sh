#!/bin/bash
# Measures how long quitting actually takes, end to end, on a Debug build (Greenroom Rooms). Never a Release
# build: that one is Greenroom itself (com.sibhimanyu.greenroom), with its real data.
#
#   scripts/measure-quit.sh [settle-seconds]
#
# Why this exists: quit waits on the recording being finished and on the Zoom
# SDK closing its meeting, so quit latency is an integration property that no
# unit test can see. This is the harness that caught the 5.8s quit.
#
# Pass a small settle time (5) to measure a quit right after launch, a large
# one (30) for the steady state. Run both before and after touching
# windDownForQuit.
#
# Per-phase costs come from the app itself: ~/Library/Logs/Greenroom Rooms/quit.log
set -uo pipefail

SETTLE="${1:-30}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"

APP=$(ls -d "$REPO_DIR/.build/DerivedData/Build/Products/Debug/Greenroom Rooms.app" \
  "$HOME"/Library/Developer/Xcode/DerivedData/Greenroom-*/Build/Products/Debug/"Greenroom Rooms.app" 2>/dev/null | head -1)
if [ -z "$APP" ]; then
  echo "No built Greenroom Rooms.app. Build it first:" >&2
  echo "  xcodebuild -project Greenroom.xcodeproj -scheme Greenroom -configuration Debug build" >&2
  exit 1
fi
echo "app:    $APP"
echo "settle: ${SETTLE}s"

RUNNING="Greenroom Rooms.app/Contents/MacOS/Greenroom Rooms"
if pgrep -f "$RUNNING" >/dev/null; then
  echo "Greenroom Rooms is already running - quit it first so this measures a clean launch." >&2
  exit 1
fi

open "$APP"
sleep "$SETTLE"

PID=$(pgrep -f "$RUNNING" | head -1)
if [ -z "$PID" ]; then echo "Greenroom Rooms did not stay running." >&2; exit 1; fi
echo "before quit: $(pgrep -fl "$RUNNING" | tr '\n' ' ')"

START=$(python3 -c 'import time; print(time.time())')
osascript -e 'tell application id "com.sibhimanyu.greenroom.rooms" to quit' 2>/dev/null
# Poll to real process exit; the quit Apple Event returns before
# applicationShouldTerminate's terminateLater work is done.
for _ in $(seq 1 600); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 0.05
done
END=$(python3 -c 'import time; print(time.time())')

if kill -0 "$PID" 2>/dev/null; then
  echo "RESULT: Greenroom Rooms STILL ALIVE after 30s - that is the bug, not a slow quit."
else
  python3 -c "print(f'RESULT: quit wall time {($END - $START) * 1000:.0f} ms')"
fi

echo "--- per-phase (from the app) ---"
tail -3 "$HOME/Library/Logs/Greenroom Rooms/quit.log" 2>/dev/null || echo "(no quit log yet)"
