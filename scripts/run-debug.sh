#!/bin/bash
# Quit every running Greenroom Rooms (any DerivedData path), then open THIS
# worktree's Debug build without stealing focus. Never acts on Greenroom itself
# (com.sibhimanyu.greenroom): a Debug build is a separate app. Build it first with
# scripts/check.sh (or xcodebuild with -derivedDataPath .build/DerivedData).
# Extra arguments go to the app as launch arguments, e.g.
#   scripts/run-debug.sh -zoomRecord YES -zoomCoachOff YES
set -u
cd "$(dirname "$0")/.."
APP="$PWD/.build/DerivedData/Build/Products/Debug/Greenroom Rooms.app"
if [ ! -d "$APP" ]; then
  # Fall back to an Xcode-built copy whose WorkspacePath is this worktree.
  for info in "$HOME"/Library/Developer/Xcode/DerivedData/Greenroom-*/info.plist; do
    [ -f "$info" ] || continue
    ws=$(/usr/libexec/PlistBuddy -c "Print :WorkspacePath" "$info" 2>/dev/null || true)
    if [ "$ws" = "$PWD/Greenroom.xcodeproj" ]; then
      APP="$(dirname "$info")/Build/Products/Debug/Greenroom Rooms.app"; break
    fi
  done
fi
[ -d "$APP" ] || { echo "No Debug build for $PWD. Run scripts/check.sh first." >&2; exit 1; }

# Never quit it in the middle of a meeting or a recording (2026-11-29: a relaunch ended the
# owner's live meeting two minutes in). The session log says what is up: a start newer than the
# last end means a session is running. --force skips this.
if [ "${1:-}" = "--force" ]; then shift; else
  LOG="$HOME/Library/Logs/Greenroom Rooms/session.log"
  RUNNING="Greenroom Rooms.app/Contents/MacOS/Greenroom Rooms"
  if [ -f "$LOG" ] && pgrep -f "$RUNNING" >/dev/null; then
    last_start=$(grep -nE "Starting the picture|Meeting is live|Recording… \(|Recording\.\.\. \(" "$LOG" | tail -1 | cut -d: -f1)
    last_end=$(grep -nE "Session ended|Recording stopped|Recording saved|Recording kept|The recording stopped|Meeting over|Meeting status: Ended" "$LOG" | tail -1 | cut -d: -f1)
    if [ -n "$last_start" ] && [ "${last_start:-0}" -gt "${last_end:-0}" ]; then
      echo "A meeting or recording is running in Greenroom Rooms: not quitting it. Relaunch once it has ended (or pass --force)." >&2
      exit 2
    fi
  fi
fi
RUNNING="Greenroom Rooms.app/Contents/MacOS/Greenroom Rooms"
osascript -e 'tell application id "com.sibhimanyu.greenroom.rooms" to quit' >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "$RUNNING" >/dev/null || break; sleep 0.5; done
pkill -f "$RUNNING" 2>/dev/null || true

if [ $# -gt 0 ]; then open -g "$APP" --args "$@"; else open -g "$APP"; fi
echo "branch: $(git rev-parse --abbrev-ref HEAD)"
echo "commit: $(git rev-parse --short HEAD)"
echo "opened: $APP"
[ $# -eq 0 ] || echo "args:   $*"
