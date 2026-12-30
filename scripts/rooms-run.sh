#!/bin/bash
# For the user: open this workspace's Debug build, Greenroom Rooms. Checks its identity first, and quits only
# Greenroom Rooms, by its own bundle id: never Greenroom (com.sibhimanyu.greenroom). Never run by an agent. Build it first with scripts/check.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${DERIVED_DATA:-$ROOT/.build/DerivedData}/Build/Products/Debug/Greenroom Rooms.app"
"$ROOT/scripts/rooms-identity.sh" "$APP"
ID=com.sibhimanyu.greenroom.rooms
running() { pgrep -f "Greenroom Rooms.app/Contents/MacOS/Greenroom Rooms" >/dev/null; }
if running; then
  # Ask only; a meeting or a recording gets its own question, and nothing is forced.
  osascript -e "tell application id \"$ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do running || break; sleep 0.5; done
  if running; then echo "Greenroom Rooms is still running. Quit it, then run this again." >&2; exit 2; fi
fi
open "$APP"
echo "opened: $APP"
