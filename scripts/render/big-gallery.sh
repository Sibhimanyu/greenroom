#!/bin/bash
# The Gallery with 60 people on big monitors, off screen: the Gallery view window (the real
# MeetingViewContentView, page and tiers from GalleryPage.choose) and the Meeting window's
# gallery grid (the real grid maths and name chrome on stand-in bars) at 2560x1440 and 3840x2160.
# Usage: scripts/render/big-gallery.sh [outdir]   (default $TMPDIR/greenroom-render/big-gallery)
NAME=big-gallery; source "$(dirname "$0")/lib.sh"
stage_layouts
# People list's pop-up stand-in (it has the `below` flag the Layouts one lacks).
printf 'import SwiftUI\nstruct MenuPopUpOverlay: View { let label: String; var below = false; let entries: () -> [MenuEntry]; var body: some View { Color.clear } }\n' > "$STAGE/PopStub.swift"
printf 'import AppKit\nfinal class LevelMeterView: NSView { var level: Double = 0 }\n' > "$STAGE/MeterStub.swift"
printf 'enum CoordinatorController { static func sessionLog(_ s: String) {} }\n' > "$STAGE/LogStub.swift"
render big-gallery-render big-gallery-main.swift $LAYOUT_FILES "$STAGE/MeterStub.swift" "$STAGE/LogStub.swift" \
  App/UI/ParticipantConsole/SelfPreviewView.swift App/UI/ParticipantConsole/SelfViewMarkView.swift \
  App/UI/ClosureButton.swift App/UI/SelfViewRules.swift \
  App/UI/MeetingVideo/VideoTiles.swift App/Zoom/VideoFocusRules.swift App/UI/MeetingTileChrome.swift App/UI/MeetingMenuPanel.swift \
  App/UI/MeetingVideo/MeetingViewContent.swift App/UI/MeetingVideo/MeetingViewRules.swift \
  App/UI/MeetingVideo/GalleryPageRules.swift App/Zoom/VideoBudget.swift \
  App/UI/MeetingWindow/MeetingWindowLayout.swift App/UI/MeetingVideo/HandsUpPanel.swift App/Zoom/HandsUpOrdering.swift \
  App/UI/MeetingSidePanelSurface.swift App/UI/PanelTextSize.swift App/UI/PanelTextSizeRules.swift App/UI/ParticipantConsole/MeetingPeopleView.swift App/UI/ParticipantConsole/ParticipantActionRules.swift App/UI/PresentMenuSpec.swift App/UI/ParticipantConsole/WaitingRoomSection.swift App/UI/ParticipantConsole/WaitingAdmitRules.swift App/Zoom/MeetingRoomLedgers.swift
finish
