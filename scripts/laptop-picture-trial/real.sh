#!/bin/bash
# The trial through the real wiring (day 29, part 2): the app’s own sender and line, to the real presenter page in headless
# Chrome. BUILD=0 skips the build. Out: .context/d29-same-laptop/part2/
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/d29-laptop-real/"
mkdir -p "$TMPDIR" "$ROOT/.context/d29-same-laptop/part2"
FRAMEWORKS="${WEBRTC_DIR:-$ROOT/.build/DerivedDataApp/Build/Products/Debug}"
[ -d "$FRAMEWORKS/WebRTC.framework" ] || { echo "no WebRTC.framework in $FRAMEWORKS (build the app once, or set WEBRTC_DIR)"; exit 1; }
NAME="laptop-real"
TOOL="${TMPDIR}greenroom-render-stage/$NAME/$NAME"
if [ "${BUILD:-1}" = 1 ]; then
  while pgrep -x xcodebuild >/dev/null; do sleep 5; done
  RENDER_OPT="-O -target $(uname -m)-apple-macos14.0 -F $FRAMEWORKS -framework WebRTC -Xlinker -rpath -Xlinker $FRAMEWORKS"
  RENDER_NO_RUN=1
  set -- "${TMPDIR}out"
  source "$ROOT/scripts/render/lib.sh"
  source "$ROOT/scripts/rooms-sources.txt"
  write_brand
  # The mark as the program draws it, without the rest of the card drawing.
  { echo "import AppKit"; echo "enum StageCardDrawing {"
    echo "static let inkColor = NSColor(srgbRed: 0x0E/255, green: 0x24/255, blue: 0x16/255, alpha: 1)"
    echo "static let limeFill = NSColor(srgbRed: 0x78/255, green: 0xC0/255, blue: 0x00/255, alpha: 1)"
    awk '/\/\/ The Greenroom mark:/{p=1} /\/\/ MARK: The question card/{p=0} p' App/Presentation/StageCardDrawing.swift
    echo "}"; } > "$STAGE/Mark.swift"
  printf '%s\n' 'struct RoomDisplayNote { let text: String; static let mirrored = Self(text: ""), connect = Self(text: ""); static let hint = "" }' \
    > "$STAGE/DisplayNote.swift"
  { echo "import CoreVideo"; echo "import Foundation"; awk '/^final class StageBufferPool/{p=1} p{print} p&&/^}/{exit}' App/Stage/StageFrames.swift; } > "$STAGE/Pool.swift"
  renice 15 $$ >/dev/null
  render "$NAME" laptop-real-main.swift "$RENDER_DIR/swift/laptop-trial-layouts.swift" "$STAGE/DisplayNote.swift" "$RENDER_DIR/swift/rooms-one-picture-stub.swift" "$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS \
    App/Stage/StageScreenCover.swift "$STAGE/Mark.swift" App/Stage/PictureKit.swift \
    App/Stage/RoomLaptopPictureRules.swift App/Stage/RoomLaptopPictureDraw.swift App/Stage/RoomLaptopSend.swift \
    App/Presentation/RoomLaptopLine.swift App/Presentation/StageRTCRules.swift App/Stage/PeopleFrame.swift "$STAGE/Pool.swift"
fi
cd "$ROOT"
exec node "$HERE/real.js" "$TOOL" "$ROOT/.context/d29-same-laptop/part2"
