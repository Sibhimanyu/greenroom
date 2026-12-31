#!/bin/bash
# The Watch page's reactions graph: closed, open, pointed at. Off screen, sample data.
# Out: .context/tmp/watch-reactions-*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/watch-reactions.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/tmp"
NAME="rooms-watch-reactions"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS)
render "$NAME" rooms-watch-reactions-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
for f in "$OUT"/*.png; do mv -f "$f" "$ROOT/.context/tmp/watch-reactions-$(basename "$f")"; done
rm -rf "$TMPDIR"
