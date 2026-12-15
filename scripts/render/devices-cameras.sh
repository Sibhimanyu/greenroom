#!/bin/bash
# Settings > Devices > Camera (studio-recording R42.1) and Home's Camera pop-out lists (R42.3, R42.6) off screen, SAMPLE data only
# (names and symbols, never a real frame): the phone as the main camera, as the second, one camera, no camera, the facing
# switch on; light and dark. Home's camera look (R68): Blur, Image with pictures, nothing selected, Meeting and Record mode
# (`.context/home-camera-look-*.png`; pictures are the app's bundled sample backgrounds).
# Usage: scripts/render/devices-cameras.sh [outdir]   (default $TMPDIR/greenroom-render/devices-cameras; the owner's copy: .context/devices-cameras*.png)
NAME=devices-cameras; source "$(dirname "$0")/lib.sh"
write_brand
cp App/UI/SettingsKit.swift "$STAGE/Collapse.swift"
# The real camera section's drawing (the coordinator adapter and the pairing sheet are cut off).
cut=$(grep -n '^/// R39.3, R42.1: the pairing sheet' App/UI/DevicesCameraSection.swift | cut -d: -f1)
sed "$cut,\$d" App/UI/DevicesCameraSection.swift > "$STAGE/DevicesCameraContent.swift"
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import SwiftUI
enum CameraLookRules { static func showsBackground(shape: WebcamShape) -> Bool { true }
  static let mirrorTitle = "Mirror my camera"; static let mirrorHelp = "Flips your own preview only." }
/// Stand-in for the library (the real one decodes with Core Image): the bundled pictures come from $RENDER_BG (the app's own
/// sample pictures, App/Stage/Backgrounds), the user's own from $RENDER_CUSTOM when set. Never a real camera frame.
enum CameraBackgroundLibrary {
  static func isCustom(_ key: String) -> Bool { CameraBackgroundPreset.isCustomPicture(key) }
  static var customFileURL: URL? { ProcessInfo.processInfo.environment["RENDER_CUSTOM"].map { URL(fileURLWithPath: $0) } }
}
extension View { func greenroomPopover<C: View>(isPresented: Binding<Bool>, @ViewBuilder content: () -> C) -> some View { self } }
SWIFT
sed 's|Bundle.main.url(forResource: fileName, withExtension: "jpg")|ProcessInfo.processInfo.environment["RENDER_BG"].map { URL(fileURLWithPath: $0).appendingPathComponent(fileName + ".jpg") }|' App/Stage/CameraBackgroundChoice.swift > "$STAGE/CameraBackgroundChoice.swift"
export RENDER_BG="$ROOT/App/Stage/Backgrounds"
cp "$RENDER_BG/bg-3-ocean.jpg" "$STAGE/sample-custom.jpg"; export RENDER_CUSTOM="$STAGE/sample-custom.jpg"
render devices-cameras-render devices-cameras-main.swift "$STAGE/Brand.swift" "$STAGE/Collapse.swift" "$STAGE/DevicesCameraContent.swift" "$STAGE/Stubs.swift" \
  App/UI/CameraSwitchSection.swift App/Stage/StudioPageRules.swift App/Stage/CameraSourceRules.swift App/Stage/Camera2Rules.swift App/Stage/PhoneCameraRules.swift \
  App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift App/Stage/ShotDesign.swift App/Stage/DirectorRules.swift App/Stage/OverlayRules.swift App/Stage/ChatModerationRules.swift App/Layout/UnitRect.swift App/Stage/MeSceneRules.swift App/Stage/CameraShapeRules.swift \
  App/Stage/StudioStartRules.swift App/Stage/CameraPictureRules.swift App/Stage/SessionMode.swift App/Stage/ShotStandard.swift App/UI/CameraPictureSettings.swift "$STAGE/CameraBackgroundChoice.swift" App/UI/CameraLookControls.swift App/Stage/HomeCameraLookRules.swift App/Stage/RecordModeRules.swift App/Stage/RecordArrangementRules.swift App/Stage/ProgramDirector.swift App/Stage/ShotTileRules.swift App/Stage/SwitcherRules.swift App/Stage/RecordingPhase.swift App/StateAuditRules.swift App/Stage/RecordTileRules.swift App/Stage/CameraDirectorSettings.swift \
  App/UI/Tiles.swift App/UI/TileAppearance.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift App/UI/Glass.swift \
  App/UI/HomeCameraModeContent.swift App/Stage/ShareDeliveryRules.swift App/Stage/CameraModeRules.swift App/UI/HomeTilePanels.swift App/UI/HomeTilePanelRules.swift App/UI/HomeCalmRules.swift App/UI/MeetingTheme.swift \
  App/UI/VisibilitySymbols.swift App/UI/VisibilityIcon.swift App/Stage/CameraState.swift App/Stage/WebcamShape.swift \
  App/UI/RecordingPanel/RecordingPanelRules.swift

finish
