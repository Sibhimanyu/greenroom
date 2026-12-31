#!/bin/bash
# Many random editing sequences over made-up recordings: the saved document, the preview and an exported file agree,
# and nothing hidden shows. No window, no real recording.
#   scripts/rooms-edit-random.sh [count, 200] [seed] [first sequence]
# A failure prints its seed and sequence; give the same seed, count 1 and that sequence to run it alone.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/tmp
until mkdir .build/tmp/build.lock 2>/dev/null; do sleep 10; done
trap 'rmdir .build/tmp/build.lock' EXIT
log=.build/tmp/rooms-edit-random.log
xcodegen generate >/dev/null
rc=0
TEST_RUNNER_ROOM_SEQUENCES="${1:-200}" TEST_RUNNER_ROOM_SEED="${2:-20261225}" TEST_RUNNER_ROOM_FIRST="${3:-0}" \
  xcodebuild test -project Greenroom.xcodeproj -scheme GreenroomTests -destination 'platform=macOS' \
  -derivedDataPath "$PWD/.build/DerivedData" \
  -only-testing:GreenroomTests/RoomEditLiveTests/testSavedSeenAndExportedAgreeOverRandomSequences > "$log" 2>&1 || rc=$?
grep -E "error:|Executed [0-9]+ tests?," "$log" | grep -E "RoomEdit|Executed" | sort -u | cut -c1-600
exit $rc
