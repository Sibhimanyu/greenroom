#!/bin/bash
# The camera work (studio-recording R36) off screen, SAMPLE data only (flat colour stand-ins, never a real frame):
# Home's Camera pop-out with two cameras (and the notice lines), Settings > Studio with the Camera 2 and Meeting camera
# rows, and the Studio panel in Record mode (floating); light and dark.
# Usage: scripts/render/cameras.sh [outdir]   (default $TMPDIR/greenroom-render/cameras; the owner's copy: .context/cameras)
NAME=cameras; source "$(dirname "$0")/lib.sh"
write_brand
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import SwiftUI
struct MenuEntry { var title = ""; var checked = false
  static func item(_ title: String, checked: Bool = false, _ action: @escaping () -> Void) -> MenuEntry { MenuEntry(title: title, checked: checked) } }
struct MenuPopUpOverlay: View { let label: String; var below = false; let entries: () -> [MenuEntry]; var body: some View { Color.clear } }
struct PressScaleStyle: ButtonStyle { var scale: CGFloat = 0.92
  func makeBody(configuration: Configuration) -> some View { configuration.label } }
extension View {
  func greenroomGlass<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
    self.background(Color(nsColor: .windowBackgroundColor).opacity(0.9), in: shape)
      .overlay(shape.strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1))
  }
  func greenroomGlassButton(prominent: Bool = false) -> some View { self }
}
SWIFT
cat > "$STAGE/LookStub.swift" <<'SWIFT'
enum CameraLookRules { static func showsBackground(shape: WebcamShape) -> Bool { true } }
SWIFT
render cameras-render cameras-main.swift "$STAGE/Brand.swift" App/UI/MeetingTheme.swift "$STAGE/Stubs.swift" \
  App/UI/RecordingPanel/RecordingPanelView.swift App/UI/RecordingPanel/RecordingPanelRules.swift App/UI/RecordingPanel/ShotTileRules.swift \
  App/UI/RecordingPanel/ShotPreviewStore.swift App/UI/RecordingPanel/SwitcherRules.swift App/Stage/DirectorRules.swift App/Stage/Camera2Rules.swift \
  App/Stage/ShotDesign.swift App/Layout/UnitRect.swift App/Stage/OverlayRules.swift App/Stage/ChatModerationRules.swift \
  App/Stage/RecordModeRules.swift App/Stage/StudioStartRules.swift App/Stage/MeetingCameraRules.swift App/Stage/CameraSourceRules.swift \
  App/UI/Segmented.swift App/UI/SegmentedMath.swift \
  App/UI/HomeTilePanels.swift App/UI/Tiles.swift App/UI/TileAppearance.swift App/UI/SettingsKit.swift App/UI/HomeCalmRules.swift App/UI/HomeTilePanelRules.swift App/Stage/WebcamShape.swift "$STAGE/LookStub.swift" \
  App/UI/VisibilitySymbols.swift App/UI/VisibilityIcon.swift App/Stage/CameraState.swift
finish
