#!/bin/bash
# The room tests only, without building the app.
#
#   scripts/rooms-test.sh                          every class in Tests/Room*.swift
#   scripts/rooms-test.sh RoomLifeTests RoomTests  those classes
#
# The same test bundle and derived data as scripts/check.sh, run by xctest in a few processes side by side
# (ROOMS_TEST_WORKERS, 6; 1 to run one at a time). They share the xctest user defaults: should a test fail only here,
# try it with ROOMS_TEST_WORKERS=1 before trusting either answer.
# Not covered: the Greenroom and Rooms apps are not built (a file only the app compiles can be broken while this
# passes), the other tests, the page and server tests, and check.sh's three source checks other than the test list.
# check.sh before a commit.
set -uo pipefail
cd "$(dirname "$0")/.."
DD="${DERIVED_DATA:-$PWD/.build/DerivedData}"
OUT="$PWD/.build/tmp"
# check.sh's run keeps files of its own: a run by hand at the same time must not clear them.
MINE="rooms-test${ROOMS_TEST_BUILT:+-check}"
LOG="$OUT/$MINE.log"
LOCK="$OUT/build.lock"
mkdir -p "$OUT"

fail() { echo "ROOMS TESTS FAILED: $1"; exit 1; }

declared() { grep -hoE "class [A-Za-z0-9_]+ *: *XCTestCase" "$@" | awk '{print $2}' | tr -d ':' | sort -u; }
# For check.sh: which classes a run with no names would run.
if [ "${1:-}" = --list ]; then declared Tests/Room*.swift; exit 0; fi
if [ $# -gt 0 ]; then
  CLASSES="$*"
  known=$(declared Tests/*.swift)
  # Not `echo | grep -q`: grep leaves at the first match, and under pipefail echo's broken pipe reads as "not found".
  for c in $CLASSES; do grep -qx "$c" <<<"$known" || fail "no test class named $c"; done
else
  CLASSES=$(declared Tests/Room*.swift)
fi

[ "$(df -g . | awk 'NR==2 {print $4}')" -ge 3 ] || fail "under 3 GB free"

# One build at a time. Where this Mac has a queue for the lock (.build/tmp/turn.sh, first come first served), wait in
# it: it takes and frees the lock itself. Else take the lock here; only a lock this run made is ever removed.
if [ -f "$OUT/turn.sh" ] && [ -z "${ROOMS_TEST_IN_TURN:-}" ]; then
  ROOMS_TEST_IN_TURN=1 exec bash "$OUT/turn.sh" bash scripts/rooms-test.sh "$@"
fi
if [ -z "${ROOMS_TEST_IN_TURN:-}" ]; then
waited=0
until mkdir "$LOCK" 2>/dev/null; do
  [ $waited -eq 0 ] && echo "waiting for another build ($LOCK)"
  [ $waited -ge "${LOCK_WAIT:-900}" ] && fail "still locked after ${waited}s: $LOCK"
  sleep 1; waited=$((waited + 1))
done
trap 'rmdir "$LOCK" 2>/dev/null' EXIT
trap 'exit 130' INT TERM
fi
started=$(date +%s)

# ROOMS_TEST_BUILT=1 (check.sh): the bundle is already built from this tree.
if [ -z "${ROOMS_TEST_BUILT:-}" ]; then
python3 scripts/check-test-target.py || fail "a test names a type whose source file is not in GreenroomTests.sources"
if [ -f "$OUT/gen.sh" ]; then make_project="bash $OUT/gen.sh"; else make_project="xcodegen generate"; fi
nice -n 15 $make_project >"$LOG" 2>&1 || { tail -20 "$LOG"; fail "xcodegen generate"; }
nice -n 15 xcodebuild build-for-testing -project Greenroom.xcodeproj -scheme GreenroomTests \
  -destination 'platform=macOS' -derivedDataPath "$DD" >"$LOG" 2>&1 \
  || { grep -E "error:" "$LOG" | sed "s#$PWD/##" | sort -u | head -30; fail "the test build"; }
fi
built=$(date +%s)
BUNDLE="$DD/Build/Products/Debug/GreenroomTests.xctest"
[ -d "$BUNDLE" ] || fail "no test bundle at $BUNDLE"

# A slow class (by the last run's times; on a first run, the four known ones) has a process of its own and goes
# first; the rest go eight to a process.
TIMES="$OUT/rooms-test-times.txt"
if [ -s "$TIMES" ]; then slow=$(sort -k2 -rn "$TIMES" | awk '$2 >= 3 {print $1}')
else slow="RoomEditSecretTests RoomEditSecretWordsTests RoomEditLiveTests RoomBoardPictureTests RoomGuestsPictureTests"; fi
RUN="$OUT/$MINE-run"
rm -rf "$RUN"; mkdir -p "$RUN"
: >"$RUN/shards"
asked=" $(echo $CLASSES) "
for c in $slow; do case "$asked" in *" $c "*) echo "GreenroomTests.$c" >>"$RUN/shards" ;; esac; done
for c in $CLASSES; do grep -qx "GreenroomTests.$c" "$RUN/shards" || echo "GreenroomTests.$c"; done |
  awk '{ line = line (line ? "," : "") $0; if (++n == 8) { print line; line = ""; n = 0 } } END { if (line) print line }' >"$RUN/rest"
cat "$RUN/rest" >>"$RUN/shards"
# Each process: its own log, and its exit status beside it.
awk '{print NR, $0}' "$RUN/shards" | BUNDLE="$BUNDLE" RUN="$RUN" xargs -P "${ROOMS_TEST_WORKERS:-6}" -n 2 sh -c \
  'nice -n 15 xcrun xctest -XCTest "$1" "$BUNDLE" >"$RUN/$0.log" 2>&1; echo $? >"$RUN/$0.rc"'

: >"$LOG"
broken=""
failed_process=""
n=0
while read -r list; do
  n=$((n + 1))
  cat "$RUN/$n.log" >>"$LOG"
  rc=$(cat "$RUN/$n.rc" 2>/dev/null || echo "none")
  [ "$rc" = 0 ] || failed_process="$n.log (status $rc)"
  # 0 is a pass and 1 a failed test; anything else (a crash, a kill) means the rest of that process never ran.
  if [ "$rc" != 0 ] && [ "$rc" != 1 ]; then
    last=$(grep -E "^Test Case .* started\.$" "$RUN/$n.log" | tail -1)
    broken="${broken}crashed (status $rc) in: ${last:-$list}
"
  fi
done <"$RUN/shards"

# Failed assertions and failed tests.
grep -E "^/.*: error:|^Test Case .* failed " "$LOG" | sed "s#$PWD/##" | awk '!seen[$0]++' | head -60
# "class tests failures skipped", one line each; and "class seconds" for the next run's order.
awk '/^Test Case .-\[GreenroomTests\./ && / (passed|failed|skipped) \(/ {
       split($0, a, /GreenroomTests\./); split(a[2], b, " "); n[b[1]]++
       if ($0 ~ / failed \(/) f[b[1]]++; if ($0 ~ / skipped \(/) s[b[1]]++
       split($0, d, / \(/); t[b[1]] += d[2] + 0 }
     END { for (c in n) { print c, n[c], f[c] + 0, s[c] + 0; printf "%s %.1f\n", c, t[c] > times } }' \
  times="$RUN/times" "$LOG" | sort >"$OUT/$MINE-classes.txt"
if [ -s "$RUN/times" ]; then
  cat "$RUN/times" "$TIMES" 2>/dev/null | awk '!seen[$1]++' >"$RUN/all-times" && cp "$RUN/all-times" "$TIMES"
fi
totals=$(awk '{t += $2; f += $3; s += $4} END {printf "%d tests in %d classes, %d failed, %d skipped", t, NR, f, s}' "$OUT/$MINE-classes.txt")
echo "$totals; build $((built - started))s, tests $(( $(date +%s) - built ))s (.build/tmp/$MINE-classes.txt, $MINE.log)"

[ -z "$broken" ] || { printf '%s' "$broken"; fail "a test process stopped part-way (the count above is not the whole run)"; }
for c in $CLASSES; do grep -q "^$c " "$OUT/$MINE-classes.txt" || fail "$c ran no tests"; done
[ "$(awk '{f += $3} END {print f + 0}' "$OUT/$MINE-classes.txt")" -eq 0 ] || fail "see above"
[ -z "$failed_process" ] || fail "no test failed, yet a test process did: .build/tmp/$MINE-run/$failed_process"
echo "ROOMS TESTS OK"
