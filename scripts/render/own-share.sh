#!/bin/bash
# The Meeting window's gallery with "Your screen" as one more tile (studio-recording R19.11), off screen:
# the real grid maths, tile chrome and OwnShareView, a grey placeholder plate, colour blocks for people.
# Usage: scripts/render/own-share.sh [outdir]   (default $TMPDIR/greenroom-render/own-share)
NAME=own-share; source "$(dirname "$0")/lib.sh"
stage_layouts
printf 'import SwiftUI\nstruct MenuPopUpOverlay: View { let label: String; var below = false; let entries: () -> [MenuEntry]; var body: some View { Color.clear } }\n' > "$STAGE/PopStub.swift"
printf 'import AppKit\nfinal class LevelMeterView: NSView { var level: Double = 0 }\n' > "$STAGE/MeterStub.swift"
printf 'enum CoordinatorController { static func sessionLog(_ s: String) {} }\n' > "$STAGE/LogStub.swift"
# OwnShareView alone, copied out of OwnShareFeed.swift (the feed is coordinator-bound).
{ echo "import AppKit"; awk '/^\/\/\/ A flat picture view/{p=1} /^@MainActor/{p=0} p{print}' App/UI/MeetingWindow/OwnShareFeed.swift; } > "$STAGE/OwnShareView.swift"
grep -q "class OwnShareView" "$STAGE/OwnShareView.swift" || { echo "render: OwnShareView not found" >&2; exit 1; }
render own-share-render own-share-main.swift $LAYOUT_FILES "$STAGE/MeterStub.swift" "$STAGE/LogStub.swift" "$STAGE/OwnShareView.swift" \
  App/UI/MeetingVideo/VideoTiles.swift App/UI/MeetingTileChrome.swift App/UI/MeetingMenuPanel.swift \
  App/UI/MeetingVideo/MeetingViewContent.swift App/UI/MeetingVideo/MeetingViewRules.swift \
  App/UI/MeetingVideo/GalleryPageRules.swift App/Zoom/VideoBudget.swift \
  App/UI/MeetingWindow/MeetingWindowLayout.swift App/UI/MeetingVideo/HandsUpPanel.swift App/Zoom/HandsUpOrdering.swift \
  App/UI/MeetingSidePanelSurface.swift App/UI/PanelTextSize.swift App/UI/PanelTextSizeRules.swift App/UI/ParticipantConsole/MeetingPeopleView.swift App/UI/ParticipantConsole/ParticipantActionRules.swift App/UI/PresentMenuSpec.swift \
  App/UI/ParticipantConsole/WaitingRoomSection.swift App/UI/ParticipantConsole/WaitingAdmitRules.swift App/Zoom/MeetingRoomLedgers.swift \
  App/UI/ParticipantConsole/SelfPreviewView.swift App/UI/ParticipantConsole/SelfViewMarkView.swift \
  App/UI/ClosureButton.swift App/UI/SelfViewRules.swift App/Zoom/VideoFocusRules.swift
finish
