#!/bin/bash
# Keep the last 5 minutes: the settings row, the clip menu with nothing recording, and a clip in Recordings, off screen
# on sample data. Out: .context/d29-last-five/*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/lastfive.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/d29-last-five"
NAME="rooms-last-five"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS)
render "$NAME" rooms-last-five-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
mv -f "$OUT"/*.png "$ROOT/.context/d29-last-five/"
rm -rf "$TMPDIR"
