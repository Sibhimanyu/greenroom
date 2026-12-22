#!/bin/bash
# The Recording panel list (studio recording, R53; the Studio control room before it, R20) off screen, sample data: four fake people, one
# sharing, a take running, colour stand-ins for every picture; floating panel and Meeting window
# side panel (side-panel-*.png, its real 320 pt width), light and dark.
# Usage: scripts/render/recording-panel.sh [outdir]
# (default $TMPDIR/greenroom-render/recording-panel)
NAME=recording-panel; source "$(dirname "$0")/lib.sh"
write_brand
# The pop-up menu is an AppKit bridge; a clear stand-in keeps the layout. PressScaleStyle lives
# beside the annotation toolbar, which needs the drawing model.
cat > "$STAGE/Stubs.swift" <<'SWIFT'
import SwiftUI
struct MenuEntry { var title = ""; var checked = false
  static func item(_ title: String, checked: Bool = false, _ action: @escaping () -> Void) -> MenuEntry { MenuEntry(title: title, checked: checked) } }
struct MenuPopUpOverlay: View { let label: String; var below = false; let entries: () -> [MenuEntry]; var body: some View { Color.clear } }
struct PressScaleStyle: ButtonStyle { var scale: CGFloat = 0.92
  func makeBody(configuration: Configuration) -> some View { configuration.label } }
extension View { func unavailable(because reason: String?) -> some View { self } }
SWIFT
# Liquid Glass does not draw in an off-screen window (its text comes out unresolved), so the glass
# is stood in for by a flat window-colour fill and hairline; the real panel is `.greenroomGlass`.
cat >> "$STAGE/Stubs.swift" <<'SWIFT'
extension View {
  func greenroomGlass<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
    self.background(Color(nsColor: .windowBackgroundColor).opacity(0.9), in: shape)
      .overlay(shape.strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1))
  }
  func greenroomGlassButton(prominent: Bool = false) -> some View { self }
}
SWIFT
# The real Collapsible (SettingsKit's first 117 lines) and the real switch row, cut out of their files: the pop-over's
# widths are only honest with the real layouts (a stand-in hid the overflow the owner saw, R24.9).
sed -n 1,117p App/UI/SettingsKit.swift > "$STAGE/Collapse.swift"
{ echo 'import SwiftUI'; sed -n '/^struct HomeTileToggleRow/,/^}/p' App/UI/HomeTilePanels.swift; } > "$STAGE/ToggleRow.swift"
PANEL_NO_GLASS="$STAGE/Brand.swift App/UI/MeetingTheme.swift"
render recording-panel-render recording-panel-main.swift $PANEL_NO_GLASS "$STAGE/Stubs.swift" \
  App/UI/RecordingPanel/RecordingPanelView.swift App/UI/RecordingPanel/RecordingPanelRules.swift App/Stage/ShotTileRules.swift App/Stage/RecordModeRules.swift App/Stage/StudioStartRules.swift \
  App/UI/RecordingPanel/ShotPreviewStore.swift App/Stage/SwitcherRules.swift App/Stage/RecordingPhase.swift App/UI/RecordingPanel/PanelListRules.swift App/Stage/StudioPageRules.swift App/Stage/CameraSourceRules.swift App/Stage/PhoneCameraRules.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift App/Stage/DirectorRules.swift App/UI/VisibilitySymbols.swift App/Stage/CameraState.swift App/Stage/MeSceneRules.swift App/Stage/CameraShapeRules.swift App/Stage/ShotStandard.swift App/Stage/Camera2Rules.swift App/Stage/ShotDesign.swift App/Layout/UnitRect.swift App/Stage/OverlayRules.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift "$STAGE/Collapse.swift" "$STAGE/ToggleRow.swift"
finish
