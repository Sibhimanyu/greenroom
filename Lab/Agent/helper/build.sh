#!/bin/bash
# Builds and tests the Greenroom Lab session helper.
#   1. pairing-ffi: universal liblabpairing.a + the Rust agent-side test oracle (the helper's tests link and call them)
#   2. xcodegen generate (helper/project.yml), xcodebuild build (Debug), xcodebuild test
#   3. the cross-language test: the built helper, in --selftest mode, against the real Rust agent (tests/swift_helper.rs, tests/this_mac.rs)
# Own derived data under .build/LabHelperDerivedData (never locks Greenroom's or Lab's). Prints only errors, failing
# tests and the "Executed N tests" line. Exits non-zero on any failure. Does not touch Greenroom's project or sources.
#   --no-rust   skip step 3 (and cargo entirely if liblabpairing.a already exists)
set -uo pipefail
cd "$(dirname "$0")"                       # Lab/Agent/helper
AGENT="$(cd .. && pwd)"                    # Lab/Agent
ROOT="$(cd ../../.. && pwd)"               # repo root
DD="${DERIVED_DATA:-$ROOT/.build/LabHelperDerivedData}"
LOG="$ROOT/.build/lab-helper-build.log"
mkdir -p "$ROOT/.build"
JOBS="${XCODEBUILD_JOBS:+-jobs $XCODEBUILD_JOBS}"      # for a Mac shared with other builds
fail() { echo "HELPER BUILD FAILED: $1"; exit 1; }
errors() { grep -E "^/.*: error:|^error:|Test Case .* failed|: error: -\[" "$LOG" | sort -u | head -40; }

if [ "${1:-}" != "--no-rust" ] || [ ! -f "$AGENT/target/universal/liblabpairing.a" ]; then
  "$AGENT/pairing-ffi/build-universal.sh" >"$LOG" 2>&1 || { tail -20 "$LOG"; fail "pairing-ffi build"; }
fi

xcodegen generate --spec project.yml >"$LOG" 2>&1 || { tail -20 "$LOG"; fail "xcodegen generate"; }

xcodebuild build $JOBS -project LabAgentHelper.xcodeproj -scheme grlab-helper -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath "$DD" >"$LOG" 2>&1
if [ $? -ne 0 ]; then errors; fail "GreenroomLabHelper Debug build"; fi

TEST_RUNNER_LABPAIRING_ORACLE="$AGENT/target/oracle/agent_oracle" \
xcodebuild test $JOBS -project LabAgentHelper.xcodeproj -scheme grlab-helperTests \
  -destination 'platform=macOS' -derivedDataPath "$DD" >"$LOG" 2>&1
rc=$?
errors
grep -E "Executed [0-9]+ tests?" "$LOG" | tail -1 | sed 's/^[[:space:]]*//'
[ $rc -eq 0 ] || fail "grlab-helperTests"

if [ "${1:-}" != "--no-rust" ]; then
  HELPER_BIN="$DD/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper"
  [ -x "$HELPER_BIN" ] || fail "helper binary missing at $HELPER_BIN"
  # shellcheck disable=SC1091
  source "$HOME/.cargo/env"
  (cd "$AGENT" && LABHELPER_BIN="$HELPER_BIN" cargo test --test swift_helper --test this_mac --test care >"$LOG" 2>&1)
  rc=$?
  grep -E "^test |test result|panicked|left:|right:" "$LOG"
  [ $rc -eq 0 ] || fail "swift_helper, this_mac, care (Rust: the helper's selftest against the real agent)"
fi
echo "HELPER BUILD OK"
