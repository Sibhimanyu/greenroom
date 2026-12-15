#!/bin/bash
# The shot editor (Settings > Studio > Shots, studio-recording R33) off screen, SAMPLE data only (labelled role cards,
# never a real camera frame or screen): a custom shot with a box selected, the canvas inspector, a built-in that was
# edited (Reset to default), the plain library; light and dark.
# Usage: scripts/render/shot-editor.sh [outdir]   (default $TMPDIR/greenroom-render/shot-editor)
NAME=shot-editor; source "$(dirname "$0")/lib.sh"
write_brand
# The real Collapsible (SettingsKit's first 117 lines); the geometry and the card are the workspace editor's own files.
sed -n 1,117p App/UI/SettingsKit.swift > "$STAGE/Collapse.swift"
cat > "$STAGE/LookStub.swift" <<'SWIFT'
enum CameraLookRules {
  static func showsBackground(shape: WebcamShape) -> Bool { shape != .cutout }
  static func showsRemoval(shape: WebcamShape) -> Bool { shape != .cutout }
  static let mirrorTitle = "Mirror my camera"
  static let mirrorHelp = ""
  static let sameInEveryLayout = ""
  static func summary(shape: WebcamShape, backgroundName: String, removal: BackgroundRemoval, mirror: Bool) -> String { "" }
}
SWIFT
render shot-editor-render shot-editor-main.swift "$STAGE/Brand.swift" "$STAGE/Collapse.swift" \
  App/UI/ShotEditor/ShotEditorView.swift App/UI/ShotEditor/ShotEditorCanvas.swift App/UI/LayoutCard.swift \
  App/Stage/ShotDesign.swift App/Stage/ShotStandard.swift App/Stage/StudioPageRules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift App/Stage/PhoneCameraRules.swift App/Stage/CameraModeRules.swift App/Stage/SessionMode.swift App/Stage/CameraDirectorSettings.swift App/Stage/ShotEditorRules.swift App/Stage/DirectorRules.swift App/Stage/MeSceneRules.swift App/Stage/CameraShapeRules.swift \
  App/Layout/UnitRect.swift "$STAGE/LookStub.swift" App/UI/CameraLookControls.swift App/Stage/CameraBackgroundChoice.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/WebcamShape.swift \
  App/UI/RecordingPanel/RecordingPanelRules.swift App/Stage/ShotTileRules.swift App/Stage/SwitcherRules.swift App/Stage/RecordingPhase.swift App/Stage/RecordModeRules.swift App/Stage/Camera2Rules.swift App/Stage/OverlayRules.swift App/Stage/ChatModerationRules.swift App/Stage/StudioStartRules.swift App/Stage/CameraSourceRules.swift App/Stage/CameraPictureRules.swift App/UI/GreenroomPopover.swift App/UI/PopoverPlacement.swift App/UI/Glass.swift \
  App/UI/Segmented.swift App/UI/SegmentedMath.swift App/UI/Tiles.swift App/UI/TileAppearance.swift
finish
