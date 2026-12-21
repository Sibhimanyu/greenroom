#!/bin/bash
# Greenroom Lab's one check: generate the Lab project, build GreenroomLab (Debug), run the full
# GreenroomLabTests suite. Modelled on scripts/check.sh; own derived-data path (.build/LabDerivedData) so it
# never locks Greenroom's build. Prints only errors, failing tests and the "Executed N tests" line.
# Exits non-zero on any failure. Does not touch Greenroom's project or sources.
set -uo pipefail
cd "$(dirname "$0")/.."          # Lab/
ROOT="$(cd .. && pwd)"
DD="${DERIVED_DATA:-$ROOT/.build/LabDerivedData}"
LOG="$ROOT/.build/lab-check.log"
mkdir -p "$ROOT/.build"

fail() { echo "LAB CHECK FAILED: $1"; exit 1; }

xcodegen generate >"$LOG" 2>&1 || { tail -20 "$LOG"; fail "xcodegen generate"; }

xcodebuild build -project GreenroomLab.xcodeproj -scheme GreenroomLab -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath "$DD" >"$LOG" 2>&1
if [ $? -ne 0 ]; then grep -E "^/.*error:|^error:" "$LOG" | sort -u | head -30; fail "GreenroomLab Debug build"; fi

xcodebuild test -project GreenroomLab.xcodeproj -scheme GreenroomLabTests \
  -destination 'platform=macOS' -derivedDataPath "$DD" >"$LOG" 2>&1
rc=$?
grep -E "^/.*: error:|^error:|Test Case .* failed" "$LOG" | sort -u | head -40
grep -E "Executed [0-9]+ tests?" "$LOG" | tail -1 | sed 's/^[[:space:]]*//'
[ $rc -eq 0 ] || fail "GreenroomLabTests"
echo "LAB CHECK OK"
