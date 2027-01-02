#!/bin/bash
# Every place a layout is chosen (2 Jan): the Recording panel (docked, own window, wide, with Next, the people), the
# audience panel, Displays and Room settings, off screen on sample data. Prints how tall the choices are.
# Out: .context/j2-small-buttons/<ROOMS_SHOTS or after>/*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/layoutbuttons.$$/"
into="${ROOMS_SHOTS_DIR:-$ROOT/.context/j2-small-buttons/after}"
mkdir -p "$TMPDIR" "$into"
NAME="rooms-layout-buttons"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" "$RENDER_DIR/swift/rooms-one-picture-stub.swift"
    $ROOMS_SCREENS)
render "$NAME" rooms-layout-buttons-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
mv -f "$OUT"/*.png "$into/"
rm -rf "$TMPDIR"
