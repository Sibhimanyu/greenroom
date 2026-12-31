#!/bin/bash
# Day 28, the toolbar card and the Reactions view off screen (sample data).
# Usage: scripts/render/rooms-reactions-view.sh [outdir]   (default .context/d28-reactions/view)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME=rooms-reactions-view
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
export TMPDIR="$HERE/../../.build/tmp/r1v/render/"; mkdir -p "$TMPDIR"
set -- "${1:-$HERE/../../.context/d28-reactions/view}"
source "$HERE/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
render rooms-reactions-view rooms-reactions-view-main.swift "$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS
finish
rm -rf "$TMPDIR"
