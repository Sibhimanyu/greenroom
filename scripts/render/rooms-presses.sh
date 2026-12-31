#!/bin/bash
# The header buttons of the Faces and Gallery windows, with pictures under them that are cut to fit (upright, 4:3,
# wide), one and three people: the real pages in an off-screen window, ten presses each. Prints and exits non-zero
# when a button missed one. No PNGs, nothing on screen.
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/presses.$$/"
mkdir -p "$TMPDIR"
NAME="rooms-presses"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS)
render "$NAME" rooms-presses-main.swift "${files[@]}"
rm -rf "$TMPDIR"
