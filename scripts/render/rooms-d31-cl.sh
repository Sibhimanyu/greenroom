#!/bin/bash
# Day 31 CL, the speaker, the lock and the raised hand off screen (sample data).
# Usage: scripts/render/rooms-d31-cl.sh [outdir]   (default .context/d31-CL)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME=rooms-d31-cl
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
export TMPDIR="$HERE/../../.build/tmp/d31cl/render/"; mkdir -p "$TMPDIR"
set -- "${1:-$HERE/../../.context/d31-CL}"
source "$HERE/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
render rooms-d31-cl rooms-d31-cl-main.swift "$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS
finish
rm -rf "$TMPDIR"
