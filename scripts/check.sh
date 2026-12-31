#!/bin/bash
# One check: generate the project, build Debug, run the full GreenroomTests
# suite (the room classes beside the rest, by scripts/rooms-test.sh). Uses its own derived-data path under
# .build/ so parallel worktrees and agents never lock each other's build. Prints only errors, failing tests
# and the "Executed N tests" line. Exits non-zero on any failure.
set -uo pipefail
cd "$(dirname "$0")/.."
DD="${DERIVED_DATA:-$PWD/.build/DerivedData}"  # override to keep a running build untouched
LOG="$PWD/.build/check.log"
mkdir -p .build

fail() { echo "CHECK FAILED: $1"; exit 1; }

python3 scripts/check-test-target.py || fail "a test names a type whose source file is not in GreenroomTests.sources"
python3 scripts/check-coordinator-callbacks.py || fail "a closure handed to the coordinator touches it without a main-thread hop (R109: hop, or record why it is main-only)"
python3 scripts/check-locked-reads.py || fail "a locked value is read or replaced through withLock (R103: use load()/store())"

if command -v node >/dev/null 2>&1; then
  node --test server/questions/test/mac-version.test.js >"$LOG" 2>&1 || { cat "$LOG"; fail "server minimum version differs from project.yml"; }
  for f in App/WifiCam/Web/cam.js App/WifiCam/Web/rules.js App/WifiCam/Web/present.js; do node --check "$f" || fail "$f does not parse"; done
  node scripts/test-wificam-page.js >"$LOG" 2>&1 || { cat "$LOG"; fail "phone page rules (scripts/test-wificam-page.js)"; }
fi

xcodegen generate >"$LOG" 2>&1 || { tail -20 "$LOG"; fail "xcodegen generate"; }

xcodebuild build -project Greenroom.xcodeproj -scheme Greenroom -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath "$DD" >"$LOG" 2>&1
if [ $? -ne 0 ]; then grep -E "error:" "$LOG" | sort -u | head -30; fail "Debug build"; fi

xcodebuild build-for-testing -project Greenroom.xcodeproj -scheme GreenroomTests \
  -destination 'platform=macOS' -derivedDataPath "$DD" >"$LOG" 2>&1 \
  || { grep -E "error:" "$LOG" | sort -u | head -30; fail "the test build"; }

# Every test once, in two runs side by side. The room classes (Tests/Room*.swift, about half the time) go to
# rooms-test.sh, which runs them in processes of its own; everything else runs here as before, in one process.
# What one skips is the list the other runs, so a class left out of the list is run here.
ROOM_CLASSES=$(bash scripts/rooms-test.sh --list)
[ -n "$ROOM_CLASSES" ] || fail "no room test classes listed"
skip=()
for c in $ROOM_CLASSES; do skip+=("-skip-testing:GreenroomTests/$c"); done
ROOMS_OUT="$PWD/.build/check-rooms.txt"
DERIVED_DATA="$DD" ROOMS_TEST_BUILT=1 ROOMS_TEST_IN_TURN=1 bash scripts/rooms-test.sh >"$ROOMS_OUT" 2>&1 &
rooms=$!
trap 'kill "$rooms" 2>/dev/null' EXIT

xcodebuild test-without-building -project Greenroom.xcodeproj -scheme GreenroomTests \
  -destination 'platform=macOS' -derivedDataPath "$DD" "${skip[@]}" >"$LOG" 2>&1
rc=$?
wait "$rooms"
rooms_rc=$?
trap - EXIT
grep -E "^/.*: error:|^error:|Test Case .* failed" "$LOG" | sort -u | head -40
grep -E "Executed [0-9]+ tests?" "$LOG" | tail -1 | sed 's/^[[:space:]]*//'
echo "and the rooms:"
cat "$ROOMS_OUT"
# A crash restarts the test process and the run goes on: the count above is then only what ran after it.
if grep -q "Restarting after unexpected exit" "$LOG"; then
  awk '/^Test Case .* started\.$/ { last = $0 } /Restarting after unexpected exit/ { print "crashed or timed out in: " last }' "$LOG"
  fail "GreenroomTests: the test process was restarted part-way (the count above is not the whole run)"
fi
[ $rc -eq 0 ] || fail "GreenroomTests"
[ $rooms_rc -eq 0 ] || fail "GreenroomTests: the room classes"
echo "CHECK OK"
