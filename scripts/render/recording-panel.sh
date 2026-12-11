#!/bin/bash
# The recording panel (studio recording, R14) off screen, sample data: four fake names, a
# grey stand-in for the program preview, Share + camera selected; light, dark, and two more
# shots (Everyone while recording with the choices folded away, Side by side).
# Also the Meeting window side-panel version (side-panel-*.png), at its real 320 pt width.
# Usage: scripts/render/recording-panel.sh [outdir]
# (default $TMPDIR/greenroom-render/recording-panel)
NAME=recording-panel; source "$(dirname "$0")/lib.sh"
stage_panels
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
PANEL_NO_GLASS="$(echo $PANEL_FILES | tr ' ' '\n' | grep -v 'App/UI/Glass.swift' | tr '\n' ' ')"
render recording-panel-render recording-panel-main.swift $PANEL_NO_GLASS "$STAGE/Stubs.swift" \
  App/UI/RecordingPanel/RecordingPanelView.swift App/UI/RecordingPanel/RecordingPanelRules.swift App/Stage/DirectorRules.swift
finish
