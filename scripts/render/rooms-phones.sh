#!/bin/bash
# Settings with remembered phone cameras, and the question "Forget" asks. Off screen, sample values.
# Out: .context/d31-PH/*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/phones.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/d31-PH"
NAME="rooms-phones"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS)
render "$NAME" rooms-phones-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
for f in "$OUT"/*.png; do mv -f "$f" "$ROOT/.context/d31-PH/$(basename "$f")"; done
rm -rf "$TMPDIR"
