#!/bin/bash
# The Shots control room (studio recording, R20) off screen, sample data: four fake people, one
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
# HomeTilePanels drags in the camera-look files; its switch row is stood in for here.
cat >> "$STAGE/Stubs.swift" <<'SWIFT'
struct Collapsible<C: View>: View { let hidden: Bool; @ViewBuilder let content: () -> C
  var body: some View { if !hidden { content() } } }
struct HomeTileToggleRow: View { let title: String; @Binding var isOn: Bool; var help: String?
  var body: some View { Toggle(title, isOn: $isOn).toggleStyle(.switch).font(.system(size: 13)) } }
SWIFT
PANEL_NO_GLASS="$STAGE/Brand.swift App/UI/MeetingTheme.swift"
render recording-panel-render recording-panel-main.swift $PANEL_NO_GLASS "$STAGE/Stubs.swift" \
  App/UI/RecordingPanel/RecordingPanelView.swift App/UI/RecordingPanel/RecordingPanelRules.swift App/UI/RecordingPanel/ShotTileRules.swift \
  App/UI/RecordingPanel/ShotPreviewStore.swift App/Stage/DirectorRules.swift App/Stage/OverlayRules.swift App/Stage/ChatModerationRules.swift
finish
