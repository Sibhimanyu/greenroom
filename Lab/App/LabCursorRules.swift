//
//  LabCursorRules.swift
//
//  The local cursor over a tester's picture and over the host's own controls, and the menu bar and Dock while full screen is
//  on. The rules are pure (Lab/Tests/LabCursorRulesTests.swift); below them, the small AppKit and SwiftUI pieces that apply them.
//
import AppKit
import SwiftUI

enum LabCursorKind: Equatable { case arrow, hidden, crosshair, dot, pointingHand }

enum LabCursorRules {
    enum Mode: Equatable { case view, control(captured: Bool), draw, pointer }

    /// Host controls always show a cursor. The picture's cursor applies only on the picture itself.
    static func cursor(_ mode: Mode, overPicture: Bool, overHostUI: Bool = false, overButton: Bool = false) -> LabCursorKind {
        if overButton { return .pointingHand }
        if overHostUI || !overPicture { return .arrow }
        switch mode {
        case .view: return .arrow
        case .control(let captured): return captured ? .hidden : .arrow   // captured: their own cursor is in the picture
        case .draw: return .crosshair
        case .pointer: return .dot
        }
    }
}

/// What full screen asks of the menu bar and Dock: hidden while its window is key, as they were otherwise.
struct LabPresentationState: Equatable {
    private(set) var saved: NSApplication.PresentationOptions?

    /// The options to set, safe to call again while already hidden.
    mutating func hide(current: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        if saved == nil { saved = current }
        // The auto-hide variants cannot be combined with the hide ones (AppKit raises).
        return current.subtracting([.autoHideDock, .autoHideMenuBar]).union([.hideDock, .hideMenuBar])
    }

    /// nil when nothing was hidden.
    mutating func restore() -> NSApplication.PresentationOptions? {
        defer { saved = nil }
        return saved
    }
}

// MARK: Applying them

extension LabCursorKind {
    /// Hidden is a blank image, not `NSCursor.hide()`: there is no count to leave unbalanced.
    private static let blank = NSCursor(image: NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in true }, hotSpot: NSPoint(x: 8, y: 8))
    private static let greenDot = NSCursor(image: NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
        let path = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
        NSColor(LabColor.live).setFill(); path.fill()
        NSColor.white.setStroke(); path.lineWidth = 1; path.stroke()
        return true
    }, hotSpot: NSPoint(x: 5, y: 5))

    var nsCursor: NSCursor {
        switch self {
        case .arrow: return .arrow
        case .hidden: return Self.blank
        case .crosshair: return .crosshair
        case .dot: return Self.greenDot
        case .pointingHand: return .pointingHand
        }
    }
}

extension NSView {
    /// Something else (a bar, a notice) is on top of this view at that window point. Tracking areas report moves even then.
    func labIsCovered(at windowPoint: NSPoint) -> Bool {
        guard let content = window?.contentView else { return false }
        let hit = content.hitTest(content.superview?.convert(windowPoint, from: nil) ?? windowPoint)
        return hit != nil && hit !== self
    }
}

/// Whether the pointer is on one of the host's buttons, so the bar around it does not take the hand cursor back.
private enum LabButtonHover { static var on = false }

private struct LabHandCursor: ViewModifier {
    @Binding var hovering: Bool
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content.onContinuousHover { phase in
            switch phase {
            case .active:
                hovering = true
                LabButtonHover.on = enabled
                (enabled ? NSCursor.pointingHand : .arrow).set()
            case .ended:
                hovering = false
                LabButtonHover.on = false
            }
        }
    }
}

extension View {
    /// The hand over a button, set on every move so a cursor rect underneath cannot win.
    func labHandCursor(hovering: Binding<Bool> = .constant(false)) -> some View { modifier(LabHandCursor(hovering: hovering)) }

    /// The arrow over a bar's own body.
    func labArrowCursor() -> some View {
        onContinuousHover { phase in
            if case .active = phase, !LabButtonHover.on { NSCursor.arrow.set() }
        }
    }
}
