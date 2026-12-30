#!/bin/bash
# Sessions with no full video in the recordings list, the room's card and the Watch page, off screen on sample data.
# Out: .context/d30-old-sessions/*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/held.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/d30-old-sessions"
NAME="rooms-held"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
# A made-up video, so the player has something to open.
ffmpeg -loglevel error -f lavfi -i color=c=gray:size=1280x720:rate=30:duration=4 -pix_fmt yuv420p "${TMPDIR}clip.mp4"
export HELD_CLIP="${TMPDIR}clip.mp4"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS)
render "$NAME" rooms-held-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
for f in "$OUT"/*.png; do mv -f "$f" "$ROOT/.context/d30-old-sessions/$(basename "$f")"; done
rm -rf "$TMPDIR"
