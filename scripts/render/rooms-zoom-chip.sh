#!/bin/bash
# Is the room's call on: Zoom's mark beside the room's name, its card and the bar's row, in every state.
# Out: .context/d29-zoom2/*.png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/zoom-chip.$$/"
mkdir -p "$TMPDIR" "$ROOT/.context/d29-zoom2"
NAME="rooms-zoom-chip"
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
# The console's rules are pulled in by name; the real note extends the layout code, which nothing here draws.
printf '%s\n' 'struct RoomDisplayNote { let text: String; static let mirrored = Self(text: ""), connect = Self(text: ""); static let hint = "" }' \
  > "$STAGE/DisplayNote.swift"
files=("$STAGE/DisplayNote.swift" "$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" "$RENDER_DIR/swift/rooms-one-picture-stub.swift" $ROOMS_SCREENS
       App/Stage/StageScreenCover.swift "$STAGE/Mark.swift")
render "$NAME" rooms-zoom-chip-main.swift "${files[@]}"
finish
for f in "$OUT"/*.png; do mv -f "$f" "$ROOT/.context/d29-zoom2/$(basename "$f")"; done
rm -rf "$TMPDIR"
