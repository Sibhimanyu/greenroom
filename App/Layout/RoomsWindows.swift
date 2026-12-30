//
//  RoomsWindows.swift
//  Greenroom Rooms
//
//  The register of Rooms' windows: the one place a window is made, and the one place the app's window list is read.
//  A window is made here with a kind and takes its row of the table (`RoomWindowKind.rules`); a window the everyday
//  app makes, which can be up while Rooms is, is added (`add`). Anything not in the register is not ours (macOS's own
//  strips and panels, the call kit's) and no sweep touches it. The room window is
//  SwiftUI's, so it is known by its scene identifier.
//
//  With the Rooms interface off, the two sweeps below (`toBringBack`, `inStack`) go over the app's windows as the
//  everyday Greenroom always did.
//

import AppKit

/// The base of every panel of Rooms with a class of its own: what lets the register make it.
class RoomsMadePanel: NSPanel {
    required override init(contentRect: NSRect, styleMask: NSWindow.StyleMask,
                           backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
    }

    private var pressed: (at: NSPoint, late: TimeInterval, where: String)?

    override func order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {
        if place == .out || RoomsWindows.mayShow(self) { super.order(place, relativeTo: other) }
    }
    override func orderFront(_ sender: Any?) { if RoomsWindows.mayShow(self) { super.orderFront(sender) } }
    override func orderFrontRegardless() { if RoomsWindows.mayShow(self) { super.orderFrontRegardless() } }
    override func makeKeyAndOrderFront(_ sender: Any?) {
        if RoomsWindows.mayShow(self) { super.makeKeyAndOrderFront(sender) }
    }

    /// Every press on a panel leaves one line in the log: that it came, how late, where, and what stood over it. A
    /// button that "does nothing" is then either a press that never came, one that was held up, or one that moved.
    func notePress(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let hit = contentView?.hitTest(event.locationInWindow).map { NSStringFromClass(type(of: $0)) } ?? "nothing"
            pressed = (event.locationInWindow, ProcessInfo.processInfo.systemUptime - event.timestamp, hit)
        case .leftMouseUp:
            guard let was = pressed else { return }
            pressed = nil
            let moved = hypot(event.locationInWindow.x - was.at.x, event.locationInWindow.y - was.at.y)
            CoordinatorController.sessionLog(RoomPressLine.words(
                window: title.isEmpty ? identifier?.rawValue ?? "a panel" : title, x: was.at.x, fromTop: frame.height - was.at.y,
                late: was.late, moved: moved, inFront: NSApp.isActive, modal: NSApp.modalWindow != nil, hit: was.where))
        default: break
        }
    }
}

/// The base of every other window the register makes: it too stays out of sight while its room is closing.
class RoomsMadeWindow: NSWindow {
    override func order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {
        if place == .out || RoomsWindows.mayShow(self) { super.order(place, relativeTo: other) }
    }
    override func orderFront(_ sender: Any?) { if RoomsWindows.mayShow(self) { super.orderFront(sender) } }
    override func orderFrontRegardless() { if RoomsWindows.mayShow(self) { super.orderFrontRegardless() } }
    override func makeKeyAndOrderFront(_ sender: Any?) {
        if RoomsWindows.mayShow(self) { super.makeKeyAndOrderFront(sender) }
    }
}

enum RoomPressLine {
    static func words(window: String, x: CGFloat, fromTop: CGFloat, late: TimeInterval, moved: CGFloat, inFront: Bool,
                      modal: Bool, hit: String) -> String {
        "Press: \(window) at \(Int(x)),\(Int(fromTop)), \(Int((late * 1000).rounded())) ms late, moved \(Int(moved.rounded())), "
            + "app \(inFront ? "in front" : "behind")\(modal ? ", a question is up" : "")\(hit.contains("Hosting") ? "" : ", on \(hit)")"
    }
}

@MainActor enum RoomsWindows {
    private struct Entry {
        weak var window: NSWindow?
        let kind: RoomWindowKind
    }

    private static var entries: [Entry] = []

    // MARK: Making

    static func window(_ kind: RoomWindowKind, contentRect: NSRect, styleMask: NSWindow.StyleMask) -> NSWindow {
        dress(RoomsMadeWindow(contentRect: contentRect, styleMask: styleMask, backing: .buffered, defer: false), kind)
    }

    static func panel(_ kind: RoomWindowKind, contentRect: NSRect, styleMask: NSWindow.StyleMask) -> NSPanel {
        dress(RoomsMadePanel(contentRect: contentRect, styleMask: styleMask, backing: .buffered, defer: false), kind)
    }

    static func make<W: RoomsMadePanel>(_ type: W.Type, _ kind: RoomWindowKind, contentRect: NSRect,
                                      styleMask: NSWindow.StyleMask) -> W {
        dress(type.init(contentRect: contentRect, styleMask: styleMask, backing: .buffered, defer: false), kind)
    }

    private static func dress<W: NSWindow>(_ window: W, _ kind: RoomWindowKind) -> W {
        let rules = kind.rules
        window.isReleasedWhenClosed = false
        if let level = rules.level.value { window.level = level }
        if let spaces = rules.spaces.value { window.collectionBehavior = spaces }
        // By pixels is what macOS does while nothing is said, and it cannot be unsaid: so nothing is.
        switch rules.presses {
        case .through: window.ignoresMouseEvents = true
        case .whole: window.ignoresMouseEvents = false
        case .byPixels: break
        }
        register(window, kind)
        return window
    }

    /// A window made elsewhere (the everyday app's, the island's): the sweeps know it, its looks stay its maker's.
    static func add(_ window: NSWindow, _ kind: RoomWindowKind) { register(window, kind) }

    private static func register(_ window: NSWindow, _ kind: RoomWindowKind) {
        entries.removeAll { $0.window == nil || $0.window === window }
        entries.append(Entry(window: window, kind: kind))
    }

    // MARK: Asking

    static func kind(of window: NSWindow) -> RoomWindowKind? {
        entries.first { $0.window === window }?.kind ?? (MainWindow.matches(window) ? .room : nil)
    }

    /// The room window, and any second one SwiftUI made of the same scene.
    static var mains: [NSWindow] { NSApplication.shared.windows.filter { MainWindow.matches($0) } }
    static var main: NSWindow? { mains.first }

    /// Rooms' windows whose kind answers yes.
    static func all(where wanted: (RoomWindowKind) -> Bool = { _ in true }) -> [NSWindow] {
        (wanted(.room) ? mains : []) + entries.compactMap { entry in
            entry.window.flatMap { wanted(entry.kind) && !MainWindow.matches($0) ? $0 : nil }
        }
    }

    static func all(_ kind: RoomWindowKind) -> [NSWindow] { all { $0 == kind } }
    static func isUp(_ kind: RoomWindowKind) -> Bool { all(kind).contains { $0.isVisible } }

    /// Whether the share may be given this window number.
    static func mayShare(number: Int) -> Bool {
        entries.contains { $0.window?.windowNumber == number && $0.kind.rules.mayBeShared }
    }

    // MARK: A room that has gone

    /// Whether a room is closing now; set by the live store from `RoomLife`.
    static var roomIsGoing: () -> Bool = { false }

    static func mayShow(_ window: NSWindow) -> Bool {
        kind(of: window)?.waitsOutAClosing != true || !roomIsGoing()
    }

    /// Every window of the room out of sight, in this turn. Their owners close them too; this is what makes it true
    /// of every kind in the table, whatever an owner forgets. A window in full screen is left to its owner, which
    /// takes it out of its space first. A dialog waiting for an answer is answered with no.
    static func roomGone() {
        for window in all(where: { $0.goesWithRoom }) where !window.styleMask.contains(.fullScreen) {
            if window.isVisible && NSApplication.shared.modalWindow === window { NSApplication.shared.abortModal() }
            window.orderOut(nil)
        }
    }

    // MARK: The sweeps

    /// The windows a display going may move onto one that is there.
    static func toBringBack(rooms: Bool = RoomsSurface.isOn) -> [NSWindow] {
        if rooms { return all { $0.rules.broughtBack } }
        // Everyday: all but macOS's own, and nothing at status-bar level (the loops that fill a display own those).
        return NSApplication.shared.windows.filter {
            StrandedWindowRule.isOurs(className: NSStringFromClass(type(of: $0)))
                && $0.level.rawValue < NSWindow.Level.statusBar.rawValue
        }
    }

    /// The ordinary-level windows that are up, whose stacking is kept.
    static func inStack(rooms: Bool = RoomsSurface.isOn) -> [NSWindow] {
        let windows = rooms ? all { $0.rules.keepsOrder } : NSApplication.shared.windows
        return windows.filter { $0.isVisible && $0.level == .normal }
    }
}
