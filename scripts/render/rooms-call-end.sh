#!/bin/bash
# A call ended under the room, the warning before the time limit, the call on again, and a screen nobody else sees.
# Out: .context/d29-limit/*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/call-end.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/d29-limit"
NAME="rooms-call-end"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
{ echo "import AppKit"; echo "enum StageCardDrawing {"
  echo "static let inkColor = NSColor(srgbRed: 0x0E/255, green: 0x24/255, blue: 0x16/255, alpha: 1)"
  echo "static let limeFill = NSColor(srgbRed: 0x78/255, green: 0xC0/255, blue: 0x00/255, alpha: 1)"
  awk '/\/\/ The Greenroom mark:/{p=1} /\/\/ MARK: The question card/{p=0} p' App/Presentation/StageCardDrawing.swift
  echo "}"; } > "$STAGE/Mark.swift"
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" "$RENDER_DIR/swift/rooms-one-picture-stub.swift" $ROOMS_SCREENS
       App/Stage/StageScreenCover.swift "$STAGE/Mark.swift")
render "$NAME" rooms-call-end-main.swift "${files[@]}"
finish
for f in "$OUT"/*.png; do mv -f "$f" "$ROOT/.context/d29-limit/$(basename "$f")"; done
rm -rf "$TMPDIR"
