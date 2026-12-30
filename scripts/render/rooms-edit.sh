#!/bin/bash
# Off-screen renders of the rooms editor's states with made-up words and sound. No app, no window shown, no files of
# a real recording. Out: .context/tmp/edit/<state>[-small].png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/edit/"
mkdir -p "$TMPDIR"
export ROOMS_STATES="$*"
NAME="rooms-edit"
# "measure<words>" times the page with that many made-up words instead of drawing it.
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
case "$*" in measure*) RENDER_OPT="-O -target $(uname -m)-apple-macos14.0" ;; esac
set -- "$ROOT/.context/tmp/edit"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
E=App/UI/Rooms/Edit
render rooms-edit rooms-edit-main.swift "$STAGE/Brand.swift" $ROOMS_SHARED "$RENDER_DIR/swift/rooms-harness.swift" \
  $E/RoomEditDocument.swift $E/RoomEditRules.swift $E/RoomEditPicture.swift $E/RoomEditState.swift $E/RoomEditHiding.swift \
  $E/RoomEditPage.swift $E/RoomEditCards.swift $E/RoomEditWordsView.swift App/UI/Rooms/After/Recording*.swift App/UI/Rooms/After/RoomStills.swift App/UI/Rooms/Watch/*.swift
case "$ROOMS_STATES" in measure*) exit 0 ;; esac
finish
