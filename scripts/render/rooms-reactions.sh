#!/bin/bash
# Day 28, the room's reactions and raised hands off screen (sample data; tiles of the program are a flat stand-in).
# Usage: scripts/render/rooms-reactions.sh [outdir]   (default .context/d28-reactions/r1)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME=rooms-reactions
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
export TMPDIR="$HERE/../../.build/tmp/r1d/render/"; mkdir -p "$TMPDIR"
set -- "${1:-$HERE/../../.context/d28-reactions/r1}"
source "$HERE/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
render rooms-reactions rooms-reactions-main.swift "$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS
finish
rm -rf "$TMPDIR"
