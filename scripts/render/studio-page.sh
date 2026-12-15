#!/bin/bash
# Settings > Studio built like Workspaces (studio-recording R41) off screen, SAMPLE data only (flat colour people, never a
# real frame): the scene strip with keys and the inline editor, a custom scene with a box selected (Shows and Delete under the canvas), the switch Off, more than nine scenes, and the moderation sheet; light and dark.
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
# The strip's fade rule only (LayoutEditorRules is the whole workspace editor's rules).
cat > "$STAGE/StripStub.swift" <<'SWIFT'
import CoreGraphics
enum LayoutStripRules {
  struct Fades: Equatable { var leading: Bool; var trailing: Bool }
  static func fades(offset: CGFloat, content: CGFloat, viewport: CGFloat) -> Fades { Fades(leading: offset > 1, trailing: content - viewport - offset > 1) }
}
SWIFT
render studio-page-render studio-page-main.swift "$STAGE/Brand.swift" "$STAGE/Collapse.swift" "$STAGE/FilterWords.swift" \
  App/UI/StudioPage.swift App/UI/CardStrip.swift App/Stage/StudioPageRules.swift App/Stage/StudioStartRules.swift \
  App/UI/ShotEditor/ShotEditorView.swift App/UI/ShotEditor/ShotEditorCanvas.swift App/UI/LayoutCard.swift \
  App/Stage/ShotDesign.swift App/Stage/ShotEditorRules.swift App/Stage/ShotStandard.swift App/Stage/DirectorRules.swift App/Stage/MeSceneRules.swift App/Stage/CameraShapeRules.swift App/Stage/CameraSourceRules.swift App/Stage/CameraModeRules.swift App/Stage/SessionMode.swift App/Stage/PhoneCameraRules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift \
  App/Stage/CameraPictureRules.swift App/Stage/OverlayRules.swift App/Stage/ChatModerationRules.swift App/Layout/UnitRect.swift App/Stage/CameraShapeRules.swift \
  App/UI/RecordingPanel/RecordingPanelRules.swift App/Stage/ShotTileRules.swift App/Stage/SwitcherRules.swift App/Stage/RecordingPhase.swift App/Stage/RecordModeRules.swift App/Stage/Camera2Rules.swift \
  App/UI/CameraLookControls.swift "$STAGE/LookStub.swift" "$STAGE/StripStub.swift" App/Stage/CameraBackgroundChoice.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/WebcamShape.swift \
  App/UI/Segmented.swift App/UI/SegmentedMath.swift App/UI/Tiles.swift App/UI/TileAppearance.swift \
  App/UI/GreenroomPopover.swift App/UI/PopoverPlacement.swift App/UI/Glass.swift
finish
