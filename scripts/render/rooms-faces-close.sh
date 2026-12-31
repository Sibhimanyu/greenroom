#!/bin/bash
# The Faces window through LiveRoomFaces' own sequence, off screen: opened, closed with X, seen to be gone, opened
# again; then each popped-out window's edges and corners. Prints and exits non-zero when one fails. No PNGs.
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/faces-close.$$/"
mkdir -p "$TMPDIR"
NAME="rooms-faces-close"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
# The real window, its screen swapped for one far off the display, so that nothing is ever in front of anyone.
sed -e 's/keptFrame?(screen\.visibleFrame)/keptFrame.map({ _ in OffScreen.frame })/g' \
  App/UI/Rooms/Live/RoomChatWindow.swift > "$STAGE/RoomChatWindowT.swift"
sed '/^import SwiftUI$/,$d' App/UI/WindowFrost.swift > "$STAGE/WindowFrostT.swift"
files=("$STAGE/Brand.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS "$STAGE/RoomChatWindowT.swift" App/UI/Rooms/Live/RoomTrouble.swift
  App/UI/Rooms/Live/LiveRoomFaces.swift App/Stage/RoomFrameConverter.swift App/Stage/I420Conversion.swift App/Stage/RoomPeopleScreenDemand.swift App/Stage/PeopleFrame.swift
  App/UI/Rooms/Live/RoomFrost.swift App/UI/Rooms/Live/RoomWindowDrag.swift App/UI/Rooms/Live/RoomSeenOverlay.swift
  App/UI/Rooms/Live/RoomSeenFollow.swift App/UI/Rooms/Live/RoomShareSeen.swift "$STAGE/WindowFrostT.swift" App/UI/SolidSheet.swift
  App/Stage/ShareVisibleWindows.swift App/ShareVisibilityRules.swift App/Layout/LayoutBuiltIns.swift App/Layout/WindowListRules.swift)
render "$NAME" rooms-faces-close-main.swift "${files[@]}"
rm -rf "$TMPDIR"
