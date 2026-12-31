//
//  RoomsBehind.swift
//  Greenroom Rooms
//
//  What is under a question or a sheet: it takes no press, no shortcut and no VoiceOver, so Escape and Return
//  belong to the topmost thing only. Focus goes back where it was when the question goes.
//

import AppKit
import SwiftUI

extension View {
    func roomsBehind(_ covered: Bool) -> some View { modifier(RoomsBehind(covered: covered)) }
}

private struct RoomsBehind: ViewModifier {
    let covered: Bool
    @State private var was = Was()

    private final class Was {
        weak var window: NSWindow?
        weak var responder: NSResponder?
        weak var spoken: NSObject?
    }

    func body(content: Content) -> some View {
        content
            .disabled(covered)
            .accessibilityHidden(covered)
            .onChange(of: covered) { _, now in if now { remember() } else { restore() } }
    }

    private func remember() {
        was.window = NSApp.keyWindow
        was.responder = was.window?.firstResponder
        was.spoken = NSApp.accessibilityFocusedUIElement as? NSObject
    }

    private func restore() {
        // A turn later, when what was under is enabled again.
        let was = was
        DispatchQueue.main.async {
            if let window = was.window, let responder = was.responder { window.makeFirstResponder(responder) }
            (was.spoken as? NSAccessibilityProtocol)?.setAccessibilityFocused(true)
        }
    }
}
