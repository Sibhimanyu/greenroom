#!/bin/bash
# Settings > Studio as one calm page (studio-recording R38) off screen, SAMPLE data only (flat colour people, never a
# real frame): one camera, two cameras (one free, with the replace popover state), no camera, many looks, the chat
# moderation sheet, and the look editor sheet with the camera-box look controls and the chat placement; light and dark.
# Usage: scripts/render/studio-page.sh [outdir]   (default $TMPDIR/greenroom-render/studio-page; the owner's copy: .context/studio-settings)
NAME=studio-page; source "$(dirname "$0")/lib.sh"
write_brand
sed -n 1,117p App/UI/SettingsKit.swift > "$STAGE/Collapse.swift"
# The real FilterWordsEditor only (RecordingPanelView is the whole panel).
start=$(grep -n '^struct FilterWordsEditor' App/UI/RecordingPanel/RecordingPanelView.swift | cut -d: -f1)
{ echo "import SwiftUI"; sed -n "$((start-1)),\$p" App/UI/RecordingPanel/RecordingPanelView.swift | awk 'BEGIN{d=0} {print} /^}/{exit}'; } > "$STAGE/FilterWords.swift"
cat > "$STAGE/LookStub.swift" <<'SWIFT'
enum CameraLookRules {
  static func showsBackground(shape: WebcamShape) -> Bool { shape != .cutout }
  static func showsRemoval(shape: WebcamShape) -> Bool { shape != .cutout }
  static let mirrorTitle = "Mirror my camera"
  static let sameInEveryLayout = ""
  static func summary(shape: WebcamShape, backgroundName: String, removal: BackgroundRemoval, mirror: Bool) -> String { "" }
  static let mirrorHelp = "Flips your picture like a mirror."
}
SWIFT
render studio-page-render studio-page-main.swift "$STAGE/Brand.swift" "$STAGE/Collapse.swift" "$STAGE/FilterWords.swift" \
  App/UI/StudioPage.swift App/UI/StudioCameraThumbs.swift App/Stage/StudioPageRules.swift App/Stage/StudioStartRules.swift \
  App/UI/ShotEditor/ShotEditorView.swift App/UI/ShotEditor/ShotEditorCanvas.swift App/UI/LayoutCard.swift \
  App/Stage/ShotDesign.swift App/Stage/ShotEditorRules.swift App/Stage/DirectorRules.swift App/Stage/CameraSourceRules.swift App/WifiCam/WifiCamWire.swift \
  App/Stage/MeetingCameraRules.swift App/Stage/OverlayRules.swift App/Stage/ChatModerationRules.swift App/Layout/UnitRect.swift \
  App/UI/RecordingPanel/RecordingPanelRules.swift App/UI/RecordingPanel/ShotTileRules.swift App/UI/RecordingPanel/SwitcherRules.swift App/Stage/RecordModeRules.swift App/Stage/Camera2Rules.swift \
  App/UI/CameraLookControls.swift "$STAGE/LookStub.swift" App/Stage/CameraBackgroundChoice.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/WebcamShape.swift \
  App/UI/Segmented.swift App/UI/SegmentedMath.swift App/UI/Tiles.swift App/UI/TileAppearance.swift \
  App/UI/GreenroomPopover.swift App/UI/PopoverPlacement.swift App/UI/Glass.swift
finish
