#!/bin/bash
# The rooms rehearsal: the Mac's real calls, the real service on a local port and the real pages in headless Chrome,
# joined over 127.0.0.1 (Tests/RoomRehearsalTests.swift, server/questions/test/walk/rooms-rehearsal.js).
# Run it before a deploy. Nothing is launched or shown; no camera, call or recording.
#
# Everything that runs the rehearsal is inside a macOS sandbox that refuses every address but this Mac's, and each
# half checks that it is refused before it starts. The test build before it is scripts/rooms-test.sh's own.
#
#   scripts/rooms-rehearsal.sh            build, then rehearse
#   REHEARSAL_BUILT=1 scripts/rooms-rehearsal.sh   the last build again
set -uo pipefail
cd "$(dirname "$0")/.."
DD="${DERIVED_DATA:-$PWD/.build/DerivedData}"
OUT="$PWD/.build/tmp/rehearsal"
BUNDLE="$DD/Build/Products/Debug/GreenroomTests.xctest"
mkdir -p "$OUT"
rm -f "$OUT/control" "$OUT/service.log" "$OUT/mac.log"
fail() { echo "REHEARSAL FAILED: $1"; exit 1; }

command -v node >/dev/null || fail "node is not installed"
[ -x "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" ] || [ -n "${CHROME:-}" ] || fail "Google Chrome is not installed"

if [ -z "${REHEARSAL_BUILT:-}" ]; then
  echo "building the tests"
  bash scripts/rooms-test.sh RoomRehearsalTests >"$OUT/build.log" 2>&1 || { tail -20 "$OUT/build.log"; fail "the test build"; }
fi
[ -d "$BUNDLE" ] || fail "no test bundle at $BUNDLE"

cat >"$OUT/only-this-mac.sb" <<'SB'
(version 1)
(allow default)
(deny network*)
(allow network-bind (local ip "localhost:*"))
(allow network-inbound (local ip "localhost:*"))
(allow network-outbound (remote ip "localhost:*"))
(allow network* (local unix-socket))
(allow network* (remote unix-socket))
(deny network-outbound (literal "/private/var/run/mDNSResponder"))
SB
boxed() { sandbox-exec -f "$OUT/only-this-mac.sb" "$@"; }

started=$(date +%s)
sandbox-exec -f "$OUT/only-this-mac.sb" node server/questions/test/walk/rooms-rehearsal.js "$OUT/control" >"$OUT/service.log" 2>&1 &
service=$!
trap 'kill $service 2>/dev/null; wait $service 2>/dev/null' EXIT
trap 'exit 130' INT TERM
for _ in $(seq 1 150); do
  [ -s "$OUT/control" ] && break
  kill -0 $service 2>/dev/null || break
  sleep 0.1
done
[ -s "$OUT/control" ] || { cat "$OUT/service.log"; fail "the service and browser did not start"; }

GREENROOM_REHEARSAL="$(cat "$OUT/control")" boxed xcrun xctest -XCTest GreenroomTests.RoomRehearsalTests "$BUNDLE" 2>&1 |
  tee "$OUT/mac.log" | sed -n 's/^REHEARSAL //p'
rc=${PIPESTATUS[0]}
echo "rehearsed in $(( $(date +%s) - started )) s (.build/tmp/rehearsal/mac.log, service.log)"
grep -q "with 0 failures" "$OUT/mac.log" || rc=1
grep -q "tests* skipped\|with [1-9][0-9]* tests* skipped" "$OUT/mac.log" && rc=1
if [ "$rc" != 0 ]; then
  grep -E "error:|Fatal|crash" "$OUT/mac.log" | sed "s#$PWD/##" | head -10
  fail "see above"
fi
echo "REHEARSAL OK"
