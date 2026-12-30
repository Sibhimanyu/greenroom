#!/bin/bash
# Your own view with One picture on: the program's own window frames (made-up people, written by
# RoomOwnViewPictureTests.testPicturesForTheReport) in the room window, with the label where the program put the tile.
# Run the test first. Out: .context/d29-own-view/room-*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/ownview.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/d29-own-view"
NAME="rooms-own-view"
export ROOMS_OWN_VIEW="$ROOT/.context/d29-own-view"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" "$RENDER_DIR/swift/rooms-one-picture-stub.swift"
    $ROOMS_SCREENS)
render "$NAME" rooms-own-view-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
mv -f "$OUT"/*.png "$ROOT/.context/d29-own-view/"
rm -rf "$TMPDIR"
