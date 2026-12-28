//
//  LabDrawBar.swift
//
//  The pens over a tester's picture: Greenroom's drawing model with Lab's list of tools (`LabDrawRules`), after
//  App/UI/AnnotationToolbar.swift, whose whiteboard button cannot be left out.
//
import SwiftUI

struct LabDrawBar: View {
    @ObservedObject var model: ScreenAnnotationModel
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            // Clicking the chosen tool again pauses drawing; the marks stay until Draw is turned off.
            ForEach(LabDrawRules.tools) { tool in
                let selected = model.tool == tool
                button(tool.icon, help: "\(tool.title) (\(tool.shortcut))", selected: selected) { model.tool = selected ? .pointer : tool }
            }
            divider
            ForEach(Array(ScreenAnnotationModel.colors.enumerated()), id: \.offset) { index, color in
                let name = LabDrawRules.colorName(index)
                let selected = model.color == color
                Button {
                    model.color = color
                    if model.tool == .pointer { model.tool = .pen }
                } label: {
                    Circle().fill(Color(nsColor: color)).frame(width: 18, height: 18)
                        .overlay(Circle().stroke(LabColor.ink.opacity(selected ? 0.9 : 0.25), lineWidth: selected ? 2 : 1))
                        .padding(5).contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.85))
                .labHandCursor()
                .help(name)
                .accessibilityLabel(name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            divider
            button("arrow.uturn.backward", help: "Undo (\u{2318}Z)") { model.undo() }.disabled(!model.canUndo)
            button("trash", help: "Clear the marks") { model.clear() }.disabled(!model.canUndo)
            divider
            Button("Done", action: onDone).buttonStyle(.labPill(.main, .small))
                .help("Stop drawing and clear the marks (Esc)")
                .labHandCursor()
        }
        .padding(.horizontal, 4)
        .labPillBar()
        .fixedSize()
        .labArrowCursor()
    }

    private var divider: some View {
        LabBarDivider()
    }

    private func button(_ icon: String, help: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        LabDrawToolButton(icon: icon, help: help, selected: selected, action: action)
    }
}

private struct LabDrawToolButton: View {
    let icon: String
    let help: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).labIcon(14, .semibold)
                .foregroundStyle(selected ? LabColor.onAct : LabColor.ink)
                .opacity(enabled ? 1 : 0.45)
                .frame(width: 32, height: 32)
                .background(Circle().fill(selected ? LabColor.act : hovering && enabled ? LabColor.quietDeep : LabColor.quiet))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .labHandCursor(hovering: $hovering)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
