#!/bin/bash
# Off-screen pictures, frame strips and a silent film of the live "Describe it" page, on scripted words. No app launch,
# no window shown, no microphone. scripts/render/rooms-live.sh [pictures|strips|film|try|time|jitter ...]
# Out: .context/live-describe/app/
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/live/render/"
mkdir -p "$TMPDIR" "$ROOT/.context/live-describe/app"
export ROOMS_LIVE="${*:-pictures strips film time}"
NAME=rooms-live
RENDER_OPT="${RENDER_OPT:--Onone -target $(uname -m)-apple-macos14.0}"
set -- "$ROOT/.context/live-describe/app"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" "$RENDER_DIR/swift/rooms-live-jitter.swift" $ROOMS_SCREENS)
render rooms-live rooms-live-main.swift "${files[@]}"
