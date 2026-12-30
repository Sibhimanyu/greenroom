#!/bin/bash
# A screen of yours as a window (day 30): three sizes, and its card open and closed.
# Out: .context/d30-my-screen/*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/mine.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/d30-my-screen"
NAME="rooms-mine-window"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
# The mark as the program draws it, without the rest of the card drawing.
{ echo "import AppKit"; echo "enum StageCardDrawing {"
  echo "static let inkColor = NSColor(srgbRed: 0x0E/255, green: 0x24/255, blue: 0x16/255, alpha: 1)"
  echo "static let limeFill = NSColor(srgbRed: 0x78/255, green: 0xC0/255, blue: 0x00/255, alpha: 1)"
  awk '/\/\/ The Greenroom mark:/{p=1} /\/\/ MARK: The question card/{p=0} p' App/Presentation/StageCardDrawing.swift
  echo "}"; } > "$STAGE/Mark.swift"
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS
       App/Stage/StageScreenCover.swift "$STAGE/Mark.swift")
render "$NAME" rooms-mine-window-main.swift "${files[@]}"
finish
[ -z "${RENDER_NO_RUN:-}" ] || { rm -rf "$TMPDIR"; exit 0; }
for f in "$OUT"/*.png; do mv -f "$f" "$ROOT/.context/d30-my-screen/$(basename "$f")"; done
rm -rf "$TMPDIR"
