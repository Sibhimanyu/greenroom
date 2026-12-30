#!/bin/bash
# Off-screen renders of the Greenroom Rooms screens (plans/rooms/PLAN.md, "Pictures to compare"). Each letter
# compiles the same list (scripts/rooms-sources.txt) with scripts/render/swift/rooms-<letter>-main.swift; kit
# compiles the Kit and Store alone. No app launch, no window shown.
# The room's picture in these renders (letters S and J too) is a drawn stand-in. What the engine really draws, live
# and recorded, comes from the tests: TEST_RUNNER_ROOM_STAGE_OUT=<folder> with -only-testing RoomStageLookTests.
# Usage: scripts/render/rooms.sh <A|B|C|D|E|S|ALL|kit> [state ...]     (no states: all of that letter's)
#        scripts/render/rooms.sh                                  (every letter, for all.sh)
# Out:   .build/shots/have/<letter>/<state>[-dark][-small].png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ $# -eq 0 ]; then
  for l in kit A B C D E late questions art; do "$ROOMS_DIR/rooms.sh" "$l"; done
  exit 0
fi
letter="$1"; shift
case "$letter" in
  A|B|C|D|E|S|ALL|J|chat|late|questions|second|team|kit|art) ;;
  *) echo "usage: scripts/render/rooms.sh <A|B|C|D|E|S|ALL|J|chat|late|questions|second|team|kit|art> [state ...]" >&2; exit 2 ;;
esac
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
# A stage and an output folder of this run's own, inside this workspace: two runs, of one letter too, never meet.
export TMPDIR="$ROOT/.build/tmp/rooms/$letter.$$/"
mkdir -p "$TMPDIR"
have="$ROOT/.build/shots/have/$letter"
# A failure says so and keeps its folder, with the compile log in it.
trap 's=$?; [ "$s" -eq 0 ] || echo "render: rooms $letter FAILED (exit $s); what it made is in $TMPDIR" >&2' EXIT
export ROOMS_STATES="$*"
NAME="rooms-$letter"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift")
if [ "$letter" = kit ]; then files+=($ROOMS_SHARED); else files+=($ROOMS_SCREENS); fi
# The table of questions names words Live/ keeps.
if [ "$letter" = questions ]; then files+=(App/UI/Rooms/Live/RoomPromptTable.swift); fi
render "rooms-$letter" "rooms-$letter-main.swift" "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
# Into place only when the whole run worked.
mkdir -p "$have"
mv -f "$OUT"/*.png "$have/"
echo "rooms-$letter: in $have"
rm -rf "$TMPDIR"
