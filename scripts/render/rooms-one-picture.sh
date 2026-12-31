#!/bin/bash
# "Participants see": the Share menu and its page, the sharing bar with One picture on, Room settings, the small-video
# line and the layout editor, off screen on sample data. Out: .context/d29-one-picture/*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/onepicture.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/d29-one-picture"
NAME="rooms-one-picture"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" "$RENDER_DIR/swift/rooms-one-picture-stub.swift"
    $ROOMS_SCREENS)
render "$NAME" rooms-one-picture-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
mv -f "$OUT"/*.png "$ROOT/.context/d29-one-picture/"
rm -rf "$TMPDIR"
