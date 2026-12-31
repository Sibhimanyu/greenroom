//
//  RoomWindowDrag.swift
//  Greenroom Rooms
//
//  Moving a popped-out window by its top row, title and buttons too, or by all of it when it holds only pictures.
//  A press stays a press until the pointer has gone a few points; then what was pressed is let go of far away.
//  And sizing it by its edges and corners (`RoomWindowResizeRules`), with the pointer that says which.
//

import AppKit

/// A class, as the sizing below is: moving or sizing the window tells its delegate in the same breath, and what that
/// asks of these must not be asked of a value in the middle of changing (the crash of 29 December).
@MainActor final class RoomWindowDrag {
    private var grip = RoomBarGrip()
    private var held = false
    private var dragging = false
    /// A press is down that may move the window.
    var isHeld: Bool { held }

    /// True: the event was the drag's, and goes no further. `send` is the window's own way on.
    func takes(_ event: NSEvent, of window: NSWindow, anywhere: Bool, controls: CGRect?,
                        send: (NSEvent) -> Void) -> Bool {
        switch event.type {
        case .leftMouseDown:
            dragging = false
            held = RoomWindowDragRules.begins(at: event.locationInWindow, in: window.frame.size, anywhere: anywhere,
                                               controls: controls)
            if held { grip.down(at: window.convertPoint(toScreen: event.locationInWindow), window: window.frame.origin) }
            return false
        case .leftMouseDragged where held:
            guard let origin = grip.move(to: window.convertPoint(toScreen: event.locationInWindow)) else { return false }
            if !dragging {
                dragging = true
                letGo(event, of: window, send: send)
            }
            window.setFrameOrigin(origin)
            return true
        case .leftMouseUp where held:
            held = false
            _ = grip.up()
            defer { dragging = false }
            return dragging
        default:
            return false
        }
    }

    /// Far away, so what was pressed does nothing.
    private func letGo(_ event: NSEvent, of window: NSWindow, send: (NSEvent) -> Void) {
        guard let away = NSEvent.mouseEvent(with: .leftMouseUp, location: CGPoint(x: -10_000, y: -10_000),
                                            modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                                            windowNumber: window.windowNumber, context: nil,
                                            eventNumber: event.eventNumber, clickCount: 1, pressure: 0) else { return }
        send(away)
    }
}

/// Sizing by an edge. A press there is this one's alone: the page never hears it, and the window never moves by it.
@MainActor final class RoomWindowResize {
    private var held: (side: RoomWindowResizeRules.Side, frame: CGRect, at: CGPoint)?
    private(set) var changed = false
    private var pointing = false

    var isOn: Bool { held != nil }

    /// True: the event was the edge's, and goes no further. `ended` is told once a drag that sized it is let go.
    func takes(_ event: NSEvent, of window: NSWindow, smallest: CGSize, began: () -> Void,
                        ended: () -> Void) -> Bool {
        switch event.type {
        case .leftMouseDown:
            held = nil
            changed = false
            guard let side = RoomWindowResizeRules.side(at: event.locationInWindow, in: window.frame.size)
            else { return false }
            held = (side, window.frame, window.convertPoint(toScreen: event.locationInWindow))
            point(side)
            return true
        case .leftMouseDragged:
            guard let held else { return false }
            let now = window.convertPoint(toScreen: event.locationInWindow)
            let frame = RoomWindowResizeRules.frame(held.frame, side: held.side,
                                                    by: CGSize(width: now.x - held.at.x, height: now.y - held.at.y),
                                                    smallest: smallest)
            point(held.side)
            guard frame != window.frame else { return true }
            if !changed {
                changed = true
                began()
            }
            window.setFrame(frame, display: true)
            return true
        case .leftMouseUp:
            guard held != nil else { return false }
            held = nil
            point(RoomWindowResizeRules.side(at: event.locationInWindow, in: window.frame.size))
            if changed { ended() }
            return true
        case .mouseMoved, .cursorUpdate:
            let side = RoomWindowResizeRules.side(at: event.locationInWindow, in: window.frame.size)
            point(held?.side ?? side)
            // On an edge the page must not put its own pointer back.
            return side != nil
        case .mouseExited:
            if held == nil { point(nil) }
            return false
        default:
            return false
        }
    }

    /// Nil puts the arrow back, once, and only if the pointer is one of ours.
    func point(_ side: RoomWindowResizeRules.Side?) {
        guard let side else {
            guard pointing else { return }
            pointing = false
            NSCursor.arrow.set()
            RoomWindowCursor.inBackground(false)
            return
        }
        pointing = true
        RoomWindowCursor.inBackground(true)
        RoomWindowCursor.cursor(side).set()
    }
}

@MainActor enum RoomWindowCursor {
    /// What was last asked for; the tests read it.
    private(set) static var asked = false

    static func cursor(_ side: RoomWindowResizeRules.Side) -> NSCursor {
        if #available(macOS 15.0, *) {
            let positions: [Int: NSCursor.FrameResizePosition] = [
                RoomWindowResizeRules.Side.left.rawValue: .left, RoomWindowResizeRules.Side.right.rawValue: .right,
                RoomWindowResizeRules.Side.top.rawValue: .top, RoomWindowResizeRules.Side.bottom.rawValue: .bottom,
                RoomWindowResizeRules.Side([.left, .top]).rawValue: .topLeft,
                RoomWindowResizeRules.Side([.right, .top]).rawValue: .topRight,
                RoomWindowResizeRules.Side([.left, .bottom]).rawValue: .bottomLeft,
                RoomWindowResizeRules.Side([.right, .bottom]).rawValue: .bottomRight]
            if let position = positions[side.rawValue] { return .frameResize(position: position, directions: .all) }
        }
        if side == .left || side == .right { return .resizeLeftRight }
        if side == .top || side == .bottom { return .resizeUpDown }
        return .crosshair
    }

    /// macOS lets only the app in front choose the pointer, and these windows are used while another one is. There is
    /// no public way to say otherwise; this is the window server's own switch, looked up by name, so that a macOS
    /// without it only leaves the arrow. On only while the pointer is on one of our edges.
    static func inBackground(_ on: Bool) {
        guard on != asked else { return }
        asked = on
        typealias Connection = @convention(c) () -> Int32
        typealias Set = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let anywhere = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let connection = dlsym(anywhere, "CGSMainConnectionID"), let set = dlsym(anywhere, "CGSSetConnectionProperty")
        else { return }
        let id = unsafeBitCast(connection, to: Connection.self)()
        _ = unsafeBitCast(set, to: Set.self)(id, id, "SetsCursorInBackground" as CFString,
                                             (on ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef)
    }
}
