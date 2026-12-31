//
//  RoomBarDrag.swift
//  Greenroom Rooms
//
//  Moving the bar and the G: their panel takes a drag that began anywhere behind them.
//

import AppKit
import SwiftUI

extension SharingBarWindow {
    /// Moves by a drag that began anywhere on the pill or the G (`RoomBarDragArea`): one grip for both. A drag
    /// takes the press back from whatever it began on.
    final class Panel: RoomsPressPanel {
        var mouse: () -> CGPoint = { NSEvent.mouseLocation }
        var dropped: () -> Void = {}
        var measured: (CGFloat) -> Void = { _ in }
        private var grip = RoomBarGrip()
        private var pressed: RoomBarDragView?
        private(set) var dragging = false

        /// Over the Dock and the menu bar, and past an edge by its clear parts.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

        override func sendEvent(_ event: NSEvent) {
            notePress(event)
            switch event.type {
            case .leftMouseDown:
                pressed = contentView.flatMap { area(in: $0, at: event.locationInWindow) }
                dragging = false
                if pressed != nil { grip.down(at: mouse(), window: frame.origin) }
            case .leftMouseDragged where pressed != nil:
                guard let origin = grip.move(to: mouse()) else { break }
                if !dragging {
                    dragging = true
                    cancelPress(event)
                    RoomsMenus.shared.close()
                    pressed?.began()
                }
                setFrameOrigin(origin)
                return
            case .leftMouseUp where pressed != nil:
                pressed = nil
                _ = grip.up()
                if dragging {
                    dragging = false
                    dropped()
                    return
                }
            default:
                break
            }
            super.sendEvent(event)
        }

        /// Let go far away, so what was pressed does nothing.
        private func cancelPress(_ event: NSEvent) {
            guard let away = NSEvent.mouseEvent(with: .leftMouseUp, location: CGPoint(x: -10_000, y: -10_000),
                                                modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                                                windowNumber: windowNumber, context: nil,
                                                eventNumber: event.eventNumber, clickCount: 1, pressure: 0)
            else { return }
            super.sendEvent(away)
        }

        private func area(in view: NSView, at point: CGPoint) -> RoomBarDragView? {
            if let area = view as? RoomBarDragView, area.bounds.contains(area.convert(point, from: nil)) { return area }
            return view.subviews.lazy.compactMap { self.area(in: $0, at: point) }.first
        }
    }
}

/// Behind the pill and the G: a drag that begins here moves the bar. It takes no press of its own.
struct RoomBarDragArea: NSViewRepresentable {
    /// The pill, whose width the window needs.
    var isPill = true
    var began: () -> Void = {}

    func makeNSView(context: Context) -> RoomBarDragView { RoomBarDragView() }

    func updateNSView(_ view: RoomBarDragView, context: Context) {
        view.isPill = isPill
        view.began = began
    }
}

final class RoomBarDragView: NSView {
    var isPill = false
    var began: () -> Void = {}

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        report()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        report()
    }
    private func report() {
        if isPill { (window as? SharingBarWindow.Panel)?.measured(bounds.width) }
    }
}
