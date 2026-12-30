#!/bin/bash
# The long random run over the room's screen rules (Tests/RoomScreensRunTests), with as many runs as asked for.
# Made-up displays only; no window is opened. Build the tests first, or this builds them.
# Usage: scripts/rooms-screen-runs.sh [runs]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
TEST_RUNNER_ROOM_SCREEN_RUNS="${1:-20000}" xcodebuild test -project Greenroom.xcodeproj -scheme GreenroomTests \
  -destination 'platform=macOS' -derivedDataPath "$PWD/.build/DerivedData" \
  -only-testing:GreenroomTests/RoomScreensRunTests 2>&1 |
  grep -E "ROOM_SCREEN|^seed|a=[0-9]+ b=|error: -\[|Executed 1 test|\*\* TEST"
