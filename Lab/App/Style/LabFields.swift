//
//  LabFields.swift
//
//  Text fields, switches and tick boxes. A field is a capsule (a rounded box when it has several lines) that rings
//  deep green while it is typed into; click away and it lets go (`LabFieldFocusRelease`).
//

import AppKit
import SwiftUI

struct LabFieldStyle: TextFieldStyle {
    /// Where the field sits: sand on a white page, white on a sand card.
    var fill: Color = LabColor.quiet
    var height: CGFloat = 38

    // swiftlint:disable:next identifier_name
    func _body(configuration: TextField<Self._Label>) -> some View {
        FieldBody(field: AnyView(configuration), fill: fill, height: height)
    }

    private struct FieldBody: View {
        let field: AnyView
        let fill: Color
        let height: CGFloat
        @FocusState private var focused: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: LabRadius.field, style: .circular)   // continuous grows ears on a short field
            field
                .textFieldStyle(.plain)
                .font(.lab(height < 36 ? .small : .body))
                .focused($focused)
                .padding(.horizontal, height < 36 ? 12 : 15)
                .padding(.vertical, 6)   // only shows once a field wraps: one line is shorter than the height
                .frame(minHeight: height)
                .background(hovering && enabled && !focused ? LabColor.quietDeep : fill, in: shape)
                .overlay { shape.strokeBorder(LabColor.act, lineWidth: 2).opacity(focused ? 1 : 0) }
                .contentShape(shape)
                .simultaneousGesture(TapGesture().onEnded { focused = true })
                .onHover { hovering = $0 }
                .opacity(enabled ? 1 : 0.5)
        }
    }
}

extension TextFieldStyle where Self == LabFieldStyle {
    static var lab: LabFieldStyle { LabFieldStyle() }
    static func lab(fill: Color = LabColor.quiet, height: CGFloat = 38) -> LabFieldStyle { LabFieldStyle(fill: fill, height: height) }
}

/// A click on anything that is not text ends the editing of a text field.
enum LabFieldFocusRelease {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            release(for: event)
            return event
        }
    }

    private static func release(for event: NSEvent) {
        guard let window = event.window,
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
              let content = window.contentView else { return }
        var view = content.hitTest(content.convert(event.locationInWindow, from: nil))
        while let current = view {
            if current is NSTextField || current is NSTextView { return }
            view = current.superview
        }
        window.makeFirstResponder(nil)
    }
}

/// The switch: deep green when on, its words to the left.
struct LabSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: ToggleStyle.Configuration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 10) {
                    configuration.label
                    Spacer(minLength: 8)
                    Capsule(style: .circular)
                        .fill(configuration.isOn ? LabColor.act : LabColor.surface)
                        .overlay(Capsule(style: .circular).strokeBorder(configuration.isOn ? LabColor.act : LabColor.controlLine, lineWidth: 1.5))
                        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                            Circle().fill(configuration.isOn ? LabColor.onAct : LabColor.controlLine).padding(4)
                        }
                        .frame(width: 42, height: 25)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: configuration.isOn)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(enabled ? 1 : 0.45)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        }
    }
}

/// The tick box.
struct LabCheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: ToggleStyle.Configuration
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                        .labIcon(17)
                        .foregroundStyle(configuration.isOn ? LabColor.act : LabColor.controlLine)
                    configuration.label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(enabled ? 1 : 0.45)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        }
    }
}

extension ToggleStyle where Self == LabSwitchStyle {
    static var labSwitch: LabSwitchStyle { LabSwitchStyle() }
}
extension ToggleStyle where Self == LabCheckStyle {
    static var labCheck: LabCheckStyle { LabCheckStyle() }
}
