//
//  RoomSeenFollow.swift
//  Greenroom Rooms
//
//  Keeps the sheets of a shown window on it: same place, just above, up and gone with it. Never its child windows,
//  its sheet or its tab: the capture would take them along. While it is dragged or resized they are put away, and
//  come back when the button is let go.
//

import AppKit

@MainActor final class RoomSeenFollow {
    /// Puts a sheet in front of the window numbered so, and takes one off the screen. The tests watch these.
    private let above: (NSWindow, Int) -> Void
    private let away: (NSWindow) -> Void
    private let pressed: () -> Bool
    private let visible: (NSWindow) -> Bool

    private weak var window: NSWindow?
    /// From the bottom one up.
    private var sheets: [NSWindow] = []
    private var lay: (CGRect) -> Void = { _ in }
    private(set) var dragging = false
    private var watches: [(NotificationCenter, NSObjectProtocol)] = []
    private var clicks: Any?
    private var release: Timer?

    init(above: @escaping (NSWindow, Int) -> Void = { $0.order(.above, relativeTo: $1) },
         away: @escaping (NSWindow) -> Void = { $0.orderOut(nil) },
         pressed: @escaping () -> Bool = { NSEvent.pressedMouseButtons != 0 },
         visible: @escaping (NSWindow) -> Bool = { $0.isVisible }) {
        self.above = above
        self.away = away
        self.pressed = pressed
        self.visible = visible
    }

    /// `lay` puts the sheets where they belong on a window at this frame.
    func hold(_ window: NSWindow, sheets: [NSWindow], lay: @escaping (CGRect) -> Void) {
        if self.window !== window {
            unwatch()
            self.window = window
            watch(window)
        }
        self.sheets = sheets
        self.lay = lay
        follow()
    }

    func follow() {
        guard let window else { return }
        guard RoomSeenRules.overlayShows(visible: visible(window), miniaturized: window.isMiniaturized,
                                         dragging: dragging) else { return sheets.forEach(away) }
        lay(window.frame)
        var under = window.windowNumber
        for sheet in sheets {
            above(sheet, under)
            under = sheet.windowNumber
        }
    }

    func end() {
        unwatch()
        sheets.forEach(away)
        sheets = []
        window = nil
        lay = { _ in }
    }

    /// The window is being dragged or resized: the sheets wait until the button is let go.
    private func wait() {
        guard !dragging else { return }
        dragging = true
        follow()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.letGo() }
        }
        // Common modes: a drag runs the loop in its own.
        RunLoop.main.add(timer, forMode: .common)
        release = timer
    }

    func letGo() {
        guard dragging, !pressed() else { return }
        release?.invalidate()
        release = nil
        dragging = false
        follow()
    }

    private func watch(_ window: NSWindow) {
        func on(_ name: Notification.Name, _ object: AnyObject?, in center: NotificationCenter = .default,
                _ body: @escaping @MainActor (RoomSeenFollow) -> Void) {
            // No queue: heard as it is posted, on the main thread, so nothing trails a turn behind.
            let token = center.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { if let self { body(self) } }
            }
            watches.append((center, token))
        }
        on(NSWindow.willMoveNotification, window) { $0.wait() }
        on(NSWindow.willStartLiveResizeNotification, window) { $0.wait() }
        // A move with the button down is a drag, however it began.
        on(NSWindow.didMoveNotification, window) { $0.pressed() ? $0.wait() : $0.follow() }
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didChangeScreenNotification,
                     NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification] {
            on(name, window) { $0.follow() }
        }
        on(NSWindow.willCloseNotification, window) { $0.end() }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didHideNotification,
                     NSApplication.didUnhideNotification] {
            on(name, nil) { $0.follow() }
        }
        on(NSWorkspace.activeSpaceDidChangeNotification, nil, in: NSWorkspace.shared.notificationCenter) { $0.follow() }
        // A press on the window brings it forward, over its sheets; a turn later they go back over it.
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.follow() } }
            return event
        }
    }

    private func unwatch() {
        for (center, token) in watches { center.removeObserver(token) }
        watches = []
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        release?.invalidate()
        release = nil
        dragging = false
    }
}
