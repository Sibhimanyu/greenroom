#!/bin/bash
# A picture in a layout (2 Jan): the audience chooser with no picture, with one, with own layouts, and the editor's
# Add submenu and picture part, off screen on sample data with a made-up picture. Out: .context/j2-pictures/sheet.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/layoutpictures.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/j2-pictures"
NAME="rooms-layout-pictures"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" "$RENDER_DIR/swift/rooms-one-picture-stub.swift"
    $ROOMS_SCREENS)
render "$NAME" rooms-layout-pictures-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
mv -f "$OUT"/*.png "$ROOT/.context/j2-pictures/"
rm -rf "$TMPDIR"
