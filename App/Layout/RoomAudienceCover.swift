//
//  RoomAudienceCover.swift
//  Greenroom Rooms
//
//  A room's audience screen: a borderless window exactly its display's frame, over that display's menu bar and
//  Dock, never macOS full screen (no Space of its own, no animation, no title strip, no menu bar coming down). It is
//  never key or main, cannot be moved or sized, takes presses and does nothing with them, and hides a pointer that
//  rests on it. It puts itself right after anything that may have moved it (`RoomScreenRules.Cover`).
//

import AppKit

@MainActor final class RoomAudienceCover {
    /// The room's window is in front of a picture, with no screen free: the audience's windows step down under it.
    static var roomRaised = false
    static var level: NSWindow.Level { roomRaised ? .normal : RoomWindowRules.audience }

    let window: NSPanel
    let view: RoomScreenView
    private let log: @MainActor (String) -> Void
    /// The display the room\u{2019}s plan has it on, asked at every look; its own memory only without one.
    var planned: (() -> String?)?
    private var display = ""
    private var hidden = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var looks: [DispatchWorkItem] = []

    init(screen: NSScreen, log: @escaping @MainActor (String) -> Void) {
        self.log = log
        // Non-activating: a press here does not bring Greenroom in front of the call.
        window = RoomsWindows.panel(.audience, contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel])
        view = RoomCoveringView(frame: NSRect(origin: .zero, size: screen.frame.size))
        window.title = RoomScreenRules.title
        window.level = Self.level
        window.isMovable = false
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.contentView = view
        window.setFrame(screen.frame, display: false)
        watch(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            watch(NSWorkspace.shared.notificationCenter, name)
        }
    }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keep() }
        }))
    }

    /// Put on this display, and looked at again once macOS has done what it does.
    func place(on display: String, hidden: Bool) {
        self.display = display
        self.hidden = hidden
        keep()
        looks.forEach { $0.cancel() }
        looks = [1.0, 3.0].map { delay in
            let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.keep() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        }
    }

    /// It is where it must be, and fills it.
    var fills: Bool {
        guard let screen = DisplayResolver.screen(forUUID: display) else { return false }
        return window.isVisible && !LayoutResolver.differs(window.frame, from: screen.frame, tolerance: 0.5)
    }

    /// Right again, with one line in the log only when something was wrong.
    func keep() {
        if let planned {
            // Nothing planned: it is being taken off.
            guard let wanted = planned() else { return }
            display = wanted
        }
        guard !hidden, !display.isEmpty else { return }
        guard let screen = DisplayResolver.screen(forUUID: display) else {
            // Out of sight until its display is back: macOS would put it on another one.
            if window.isVisible { window.orderOut(nil); log("its display is not there; put away.") }
            return
        }
        let seen = RoomScreenRules.Cover.Seen(
            frame: window.frame, level: window.level.rawValue,
            display: window.screen.flatMap(DisplayResolver.displayID(of:)).flatMap(DisplayResolver.uuidString(for:)),
            shown: window.isVisible)
        let wrong = RoomScreenRules.Cover.wrong(seen, display: display, frame: screen.frame, level: Self.level.rawValue)
        guard !wrong.isEmpty else { return }
        window.level = Self.level
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        log("put right: \(wrong.joined(separator: "; ")).")
    }

    func stop() {
        looks.forEach { $0.cancel() }
        looks = []
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
    }
}

extension RoomScreenView {
    /// An audience window just made: out of sight, then the page\u{2019}s plain ground, until a picture made for
    /// `revision` is there. Never an older picture or another layout\u{2019}s. Looked at now and then 60 times a second.
    func holdsBack(until revision: Int, groundAtOnce: Bool, window: NSWindow) {
        let gate = RoomRevealGate(needed: revision, since: ProcessInfo.processInfo.systemUptime, groundAtOnce: groundAtOnce)
        displayLayer.isHidden = true
        window.alphaValue = 0
        let look: (Timer?) -> Void = { [weak self, weak window] timer in
            MainActor.assumeIsolated {
                guard let self, let window else { timer?.invalidate(); return }
                switch gate.seen(drawn: RoomAudienceFeed.shared.drawnRevision, now: ProcessInfo.processInfo.systemUptime) {
                case .hidden: return
                case .ground: window.alphaValue = 1
                case .picture:
                    // Already there, or the feeder\u{2019}s own newer one.
                    if self.displayLayer.contents == nil, let frame = RoomAudienceFeed.shared.lastFrame(atLeast: revision) {
                        self.displayLayer.contents = CVPixelBufferGetIOSurface(frame)?.takeUnretainedValue()
                    }
                    self.displayLayer.isHidden = false
                    window.alphaValue = 1
                    timer?.invalidate()
                }
            }
        }
        // The first look is at once: a picture that is ready is seen in the same turn.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true, block: look)
        RunLoop.main.add(timer, forMode: .common)
        look(timer)
    }
}

/// Takes presses and does nothing with them; a pointer at rest on it is hidden after 2 s. macOS hides it only while
/// Greenroom is the app in front.
private final class RoomCoveringView: RoomScreenView {
    private var rest: Timer?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { wait() }
    override func mouseMoved(with event: NSEvent) { wait() }
    override func mouseExited(with event: NSEvent) { rest?.invalidate() }

    private func wait() {
        rest?.invalidate()
        rest = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { _ in
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }
}
