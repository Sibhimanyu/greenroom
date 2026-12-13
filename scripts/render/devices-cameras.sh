#!/bin/bash
# Settings > Devices > Camera (studio-recording R42.1) and Home's Camera pop-out lists (R42.3, R42.6) off screen, SAMPLE data only
# (names and symbols, never a real frame): the phone as the main camera, as the second, one camera, no camera, the facing
# switch on; light and dark.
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
  static let mirrorTitle = "Mirror my picture"; static let mirrorHelp = "Flips your own preview only." }
struct CameraLookModel { var background: Binding<CameraBackground>; var backgroundImage: Binding<String>; var removal: Binding<BackgroundRemoval>
  var mirror: Binding<Bool>; var chooseImage: () -> Void }
struct CameraBackgroundControl: View {
  @Binding var mode: CameraBackground; @Binding var image: String; let choose: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      GreenroomSegmented("Background", selection: $mode, options: [CameraBackground.normal, .blur, .image]) { o in
        switch o { case .normal: Text("None"); case .blur: Text("Blur"); case .image: Text("Image") } }
      if mode == .image { Text("Studio  \u{00B7}  Plants  \u{00B7}  Choose\u{2026}").font(.caption).foregroundStyle(.secondary) }
    }
  }
}
extension View { func greenroomPopover<C: View>(isPresented: Binding<Bool>, @ViewBuilder content: () -> C) -> some View { self } }
SWIFT
render devices-cameras-render devices-cameras-main.swift "$STAGE/Brand.swift" "$STAGE/Collapse.swift" "$STAGE/DevicesCameraContent.swift" "$STAGE/Stubs.swift" \
  App/UI/CameraSwitchSection.swift App/Stage/StudioPageRules.swift App/Stage/CameraSourceRules.swift App/Stage/Camera2Rules.swift App/Stage/PhoneCameraRules.swift \
  App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift App/Stage/ShotDesign.swift App/Stage/DirectorRules.swift App/Stage/OverlayRules.swift App/Stage/ChatModerationRules.swift App/Layout/UnitRect.swift App/Stage/MeSceneRules.swift App/Stage/CameraShapeRules.swift \
  App/Stage/StudioStartRules.swift App/Stage/CameraPictureRules.swift App/Stage/ShotStandard.swift App/UI/CameraPictureSettings.swift App/Stage/CameraBackgroundChoice.swift App/Stage/RecordModeRules.swift App/Stage/RecordTileRules.swift App/Stage/CameraDirectorSettings.swift \
  App/UI/Tiles.swift App/UI/TileAppearance.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift App/UI/Glass.swift \
  App/UI/HomeCameraModeContent.swift App/Stage/CameraModeRules.swift App/UI/HomeTilePanels.swift App/UI/HomeTilePanelRules.swift App/UI/HomeCalmRules.swift App/UI/MeetingTheme.swift \
  App/UI/VisibilitySymbols.swift App/UI/VisibilityIcon.swift App/Stage/CameraState.swift App/Stage/WebcamShape.swift \
  App/UI/RecordingPanel/RecordingPanelRules.swift App/UI/RecordingPanel/ShotTileRules.swift App/UI/RecordingPanel/SwitcherRules.swift

finish
