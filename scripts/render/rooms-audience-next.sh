#!/bin/bash
# The audience screen’s panel with and without Next (2 Jan), docked and wide, and its card in Displays. Off screen,
# on sample data with made-up names and pictures.
# Out: .context/j2-audience-next/sheet.png (and each picture beside it).
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/audiencenext.$$/"
into="${ROOMS_SHOTS_DIR:-$ROOT/.context/j2-audience-next}"
mkdir -p "$TMPDIR" "$into"
NAME="rooms-audience-next"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" "$RENDER_DIR/swift/rooms-one-picture-stub.swift"
    $ROOMS_SCREENS)
render "$NAME" rooms-audience-next-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
mv -f "$OUT"/*.png "$into/"
rm -rf "$TMPDIR"
