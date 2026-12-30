//
//  NewRoomStart.swift
//  Greenroom Rooms
//
//  A new room has no form: it opens at once with its name selected, ready to be typed over. This is that name.
//  Return or clicking away keeps it, Esc leaves it as it was, and an empty name is not taken.
//

import AppKit
import SwiftUI

struct NewRoomStart: View {
    let name: String
    var size: RoomsTextSize = .heading
    /// What VoiceOver calls the field.
    var label = "Room name"
    let onDone: (String) -> Void

    var body: some View {
        SelectedNameField(name: name, size: size.rawValue, label: label, onDone: onDone)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, RoomsSpace.x2)
            .padding(.vertical, RoomsSpace.x1)
            .roomsPanel(corner: RoomsCorner.tag)
    }
}

/// An NSTextField, since SwiftUI's cannot select its words as it appears.
private struct SelectedNameField: NSViewRepresentable {
    let name: String
    let size: CGFloat
    let label: String
    let onDone: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: name)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = RoomsFont.named(size, weight: 640)
        field.textColor = NSColor(Brand.ink)
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel(label)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        DispatchQueue.main.async { [weak field] in field?.selectText(nil) }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.original = name
        context.coordinator.onDone = onDone
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var original = ""
        var onDone: (String) -> Void = { _ in }
        private var isDone = false

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                finish(control.stringValue)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                finish(original)
                return true
            default:
                return false
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            finish(field.stringValue)
        }

        private func finish(_ text: String) {
            guard !isDone else { return }
            isDone = true
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            onDone(trimmed.isEmpty ? original : trimmed)
        }
    }
}
