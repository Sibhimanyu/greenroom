#!/bin/bash
# Greenroom Lab's one check: build what Lab links (the pairing library, and the agent and helper the loopback test
# runs), generate the Lab project, build GreenroomLab (Debug), run the full GreenroomLabTests suite, then the agent's, the helper's and the web
# app's own tests. --app: only the app. Modelled on scripts/check.sh; own derived-data path (.build/LabDerivedData) so it
# never locks Greenroom's build. Prints only errors, failing tests and the "Executed N tests" line.
# Exits non-zero on any failure. Does not touch Greenroom's project or sources.
set -uo pipefail
cd "$(dirname "$0")/.."          # Lab/
ROOT="$(cd .. && pwd)"
DD="${DERIVED_DATA:-$ROOT/.build/LabDerivedData}"
LOG="$ROOT/.build/lab-check.log"
mkdir -p "$ROOT/.build"

fail() { echo "LAB CHECK FAILED: $1"; exit 1; }

# M4: GreenroomLab links liblabpairing.a (SPAKE2, the agent's own Rust code). Build it when it is missing or older than its sources.
AGENT="$ROOT/Lab/Agent"
LIB="$AGENT/target/universal/liblabpairing.a"
if [ ! -f "$LIB" ] || [ -n "$(find "$AGENT/src" "$AGENT/pairing-ffi/src" "$AGENT/pairing-ffi/Cargo.toml" "$AGENT/Cargo.toml" "$AGENT/Cargo.lock" -type f -newer "$LIB" 2>/dev/null | head -1)" ]; then
  echo "building liblabpairing.a (universal) ..."
  "$AGENT/pairing-ffi/build-universal.sh" >"$LOG" 2>&1 || { tail -20 "$LOG"; fail "pairing-ffi build-universal.sh"; }
fi

# The end-to-end loopback test (Lab/Tests/LabRealAgentLoopbackTests.swift) runs the real agent and the real helper in --selftest
# mode. Build them here so it runs; the test skips with a message if a binary is missing.
AGENT_BIN="$AGENT/target/debug/grlab"
if [ ! -x "$AGENT_BIN" ] || [ -n "$(find "$AGENT/src" "$AGENT/Cargo.toml" "$AGENT/Cargo.lock" -type f -newer "$AGENT_BIN" 2>/dev/null | head -1)" ]; then
  echo "building grlab (debug) ..."
  # shellcheck disable=SC1091
  ( source "$HOME/.cargo/env" 2>/dev/null; cd "$AGENT" && cargo build -p labagent --quiet ) >"$LOG" 2>&1 || { tail -20 "$LOG"; fail "cargo build grlab"; }
  touch "$AGENT_BIN"   # cargo leaves an up-to-date binary's time alone; this keeps the staleness test above quiet
fi
HELPER_DD="$ROOT/.build/LabHelperDerivedData"
HELPER_BIN="$HELPER_DD/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper"
if [ ! -x "$HELPER_BIN" ] || [ -n "$(find "$AGENT/helper/Sources" "$AGENT/helper/project.yml" -type f -newer "$HELPER_BIN" 2>/dev/null | head -1)" ]; then
  echo "building the session helper (debug) ..."
  ( cd "$AGENT/helper" && xcodegen generate --spec project.yml && xcodebuild build -project LabAgentHelper.xcodeproj -scheme grlab-helper \
      -configuration Debug -destination 'platform=macOS' -derivedDataPath "$HELPER_DD" ) >"$LOG" 2>&1 \
    || { grep -E "^/.*error:|^error:" "$LOG" | sort -u | head -20; fail "session helper build"; }
fi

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
if [ "${1:-}" = "--app" ]; then echo "LAB CHECK OK (app only)"; exit 0; fi

echo "agent tests ..."
( source "$HOME/.cargo/env" 2>/dev/null; cd "$AGENT" && LABHELPER_BIN="$HELPER_BIN" cargo test --workspace --no-fail-fast ) >"$LOG" 2>&1
rc=$?
grep -E "^test .* FAILED|^error" "$LOG" | sort -u | head -40
grep '^test result' "$LOG" | awk '{p+=$4; f+=$6} END {print "agent: " p " passed, " f " failed"}'
[ $rc -eq 0 ] || fail "agent tests"

echo "helper tests ..."
"$AGENT/helper/build.sh" --no-rust || fail "helper tests"

echo "web app tests ..."
( cd "$ROOT/server/lab" && npm test ) >"$LOG" 2>&1
rc=$?
grep -E "^not ok|^# (pass|fail|skipped)|^ℹ (pass|fail|skipped)|^✖" "$LOG" | head -40
[ $rc -eq 0 ] || fail "server/lab tests"
echo "LAB CHECK OK"
