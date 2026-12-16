//
//  ConsoleField.swift
//  Greenroom
//
//  The Stage console's ONE text field look (owner, 2026-12-16): the notes box and the "Add a question" line share the
//  same fill, radius, border, focus ring, padding and text size (`consoleFieldBox`), so they cannot drift apart.
//
//  `PlaceholderTextArea` is the multi-line field. It is not a `TextEditor` with a hand-padded placeholder (the caret sat
//  higher and further left than the placeholder, and the gap changed with the text size): it is one NSTextView that has no
//  inset of its own and draws its placeholder at the very point the first typed character will land, from the same font.
//  So caret and placeholder start together at every text size. The one-line field uses a plain `TextField`, whose
//  placeholder is the caret's own by construction.
//
import AppKit
import SwiftUI

enum ConsoleFieldStyle {
    static let radius: CGFloat = 10
    static let horizontal: CGFloat = 10
    static let vertical: CGFloat = 8
    static let textSize: CGFloat = 13
    static let fill = 0.05
    static let border = 0.12
}

extension View {
    /// The box: fill, radius, hairline border, the green focus ring (2pt), and the padding.
    func consoleFieldBox(focused: Bool) -> some View {
        padding(.horizontal, ConsoleFieldStyle.horizontal).padding(.vertical, ConsoleFieldStyle.vertical)
            .background(RoundedRectangle(cornerRadius: ConsoleFieldStyle.radius, style: .continuous)
                .fill(Color.primary.opacity(ConsoleFieldStyle.fill)))
            .overlay(RoundedRectangle(cornerRadius: ConsoleFieldStyle.radius, style: .continuous)
                .strokeBorder(focused ? Brand.green : Color.primary.opacity(ConsoleFieldStyle.border), lineWidth: focused ? 2 : 1))
    }
}

/// The one-line field: a plain TextField in the shared box.
struct ConsoleLineField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void
    /// Focus the field as it appears and keep it after Return (a box opened in place, such as "Add" and "Reply").
    var autofocus = false
    /// Esc: the box closes.
    var onCancel: (() -> Void)?
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: ConsoleFieldStyle.textSize))
            .focused($focused)
            .onSubmit { onSubmit(); if autofocus { focused = true } }
            .onExitCommand { onCancel?() }
            .onAppear { if autofocus { DispatchQueue.main.async { focused = true } } }
            .consoleFieldBox(focused: focused)
            .accessibilityLabel(placeholder)
    }
}

/// The multi-line field in the shared box: wraps, scrolls, no inset of its own.
struct ConsoleTextArea: View {
    let placeholder: String
    @Binding var text: String
    var isEnabled = true
    @State private var focused = false

    var body: some View {
        PlaceholderTextArea(text: $text, placeholder: placeholder, isEnabled: isEnabled, focused: $focused)
            .consoleFieldBox(focused: focused)
            .accessibilityLabel(placeholder)
    }
}

struct PlaceholderTextArea: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var isEnabled = true
    @Binding var focused: Bool
    var fontSize: CGFloat = ConsoleFieldStyle.textSize

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let view = PlaceholderTextView()
        view.delegate = context.coordinator
        view.coordinator = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? PlaceholderTextView else { return }
        let font = NSFont.systemFont(ofSize: fontSize)
        if view.font != font { view.font = font }
        view.textColor = .labelColor
        view.placeholder = placeholder
        view.isEditable = isEnabled
        view.isSelectable = isEnabled
        if view.string != text { view.string = text }
        view.needsDisplay = true
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlaceholderTextArea
        init(_ parent: PlaceholderTextArea) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            if parent.text != view.string { parent.text = view.string }
        }
        func focusChanged(_ on: Bool) {
            DispatchQueue.main.async { if self.parent.focused != on { self.parent.focused = on } }
        }
    }
}

/// An NSTextView that draws its placeholder where the caret will be: the text container's origin plus the line fragment
/// padding, in the field's own font.
final class PlaceholderTextView: NSTextView {
    var placeholder = ""
    weak var coordinator: PlaceholderTextArea.Coordinator?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty, !hasMarkedText() else { return }
        let origin = textContainerOrigin
        let point = NSPoint(x: origin.x + (textContainer?.lineFragmentPadding ?? 0), y: origin.y)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: ConsoleFieldStyle.textSize),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        placeholder.draw(at: point, withAttributes: attributes)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { coordinator?.focusChanged(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { coordinator?.focusChanged(false) }
        return ok
    }
}
