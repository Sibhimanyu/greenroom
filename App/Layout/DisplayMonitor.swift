//
//  DisplayMonitor.swift
//  Greenroom
//
//  One place that hears about displays coming and going, so nothing else has
//  to. Plugging an HDMI cable in or pulling it out fires a burst of events
//  over a second or two (the display goes, then the arrangement is rebuilt,
//  then the Spaces follow); acting on each one tears things down while macOS
//  is still deciding. This waits for the burst to end - `settleSeconds` with
//  nothing new - and then says so once.
//
//  Two sources, because neither is complete alone: the CoreGraphics
//  reconfiguration callback fires for displays NSScreen does not list yet
//  (mirroring, a display asleep), and NSApplication's notification fires
//  after AppKit's own screen list is current, which is what window placement
//  reads.
//
import AppKit
import CoreGraphics

@MainActor
final class DisplayMonitor {
    static let shared = DisplayMonitor()

    /// What changed in one settled burst.
    struct Change {
        let before: [String]            // display UUIDs
        let after: [String]
        var displaySetChanged: Bool { Set(before) != Set(after) }
        var added: [String] { after.filter { !before.contains($0) } }
        var removed: [String] { before.filter { !after.contains($0) } }
    }

    /// Quiet time that counts as "the displays have settled".
    nonisolated static let settleSeconds: TimeInterval = 1.0

    private var started = false
    private var handlers: [(Change) -> Void] = []
    private var settleTask: Task<Void, Never>?
    private var lastEvent = Date.distantPast
    /// A reconfiguration has begun and its "done" has not arrived.
    private(set) var reconfiguring = false
    private var known: [String] = []
    private var shapes: [DisplayChange.Shape] = []
    /// A display was added or taken away in this burst: acted on even if all is as before at its end.
    private var plugged = false

    /// Called on the main thread once per settled burst.
    func onChange(_ handler: @escaping (Change) -> Void) {
        handlers.append(handler)
        start()
    }

    private func start() {
        guard !started else { return }
        started = true
        known = Self.connectedUUIDs()
        shapes = Self.currentShapes()
        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            let beginning = flags.contains(.beginConfigurationFlag)
            let plug = !flags.intersection([.addFlag, .removeFlag]).isEmpty
            DispatchQueue.main.async {
                MainActor.assumeIsolated { DisplayMonitor.shared.noteEvent(beginning: beginning, plug: plug) }
            }
        }, nil)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DisplayMonitor.shared.noteEvent(beginning: false) }
        }
    }

    private func noteEvent(beginning: Bool, plug: Bool = false) {
        // macOS says so with nothing different: not an event at all.
        if !beginning, !plug, !reconfiguring, settleTask == nil, DisplayChange.same(Self.currentShapes(), shapes) { return }
        if plug { plugged = true }
        lastEvent = Date()
        if beginning { reconfiguring = true }
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.settleSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.reconfiguring = false
            self.settleTask = nil
            let shapes = Self.currentShapes()
            let plugged = self.plugged
            self.plugged = false
            guard plugged || !DisplayChange.same(shapes, self.shapes) else { return }
            self.shapes = shapes
            let now = Self.connectedUUIDs()
            let change = Change(before: self.known, after: now)
            self.known = now
            for handler in self.handlers { handler(change) }
        }
    }

    /// Waits until no display event has arrived for `quietFor` seconds, up to
    /// `timeout`. Returns true when it was quiet, false when it gave up. Used
    /// before the two calls the Zoom SDK is touchiest about - installing the
    /// picture and starting the meeting - so neither lands in the middle of
    /// a cable being pulled.
    func awaitQuiet(quietFor: TimeInterval = 1.5, timeout: TimeInterval = 6) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if DisplayChange.isStill(reconfiguring: reconfiguring, since: Date().timeIntervalSince(lastEvent), quietFor: quietFor) {
                return true
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return false
    }

    // MARK: Reading the displays

    static func connectedUUIDs() -> [String] {
        DisplayResolver.connectedDisplays().map(\.id)
    }

    static func currentShapes() -> [DisplayChange.Shape] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).map { id in
            let mode = CGDisplayCopyDisplayMode(id)
            let of = CGDisplayMirrorsDisplay(id)
            return DisplayChange.Shape(
                id: DisplayResolver.uuidString(for: id) ?? String(id), frame: CGDisplayBounds(id),
                scale: mode.map { Double($0.pixelWidth) / Double(max($0.width, 1)) } ?? 1,
                mirrors: of == kCGNullDirectDisplay ? nil : DisplayResolver.uuidString(for: of),
                main: id == CGMainDisplayID())
        }
    }

    static func connectedForCapture() -> [DisplayPlan.Display] {
        DisplayResolver.connectedDisplays().map {
            DisplayPlan.Display(uuid: $0.id, pixelSize: CGSize(width: $0.pixelWidth, height: $0.pixelHeight))
        }
    }

    static func describe(_ uuids: [String]) -> String {
        let names = uuids.compactMap { DisplayResolver.screen(forUUID: $0)?.localizedName }
        return names.isEmpty ? "none" : names.joined(separator: ", ")
    }

    // MARK: Windows

    private var rescueTask: Task<Void, Never>?

    /// After a display change: once the displays have been quiet for
    /// `StrandedWindowRule.settleSeconds` (a newer change starts the wait again),
    /// moves any window of ours whose frame is on no listed screen onto one that
    /// is there (R45.7). A window on a screen still listed is never moved, however
    /// little of it shows: AirPlay renegotiating reports "settings changed" with
    /// both screens listed and their areas briefly wrong.
    func scheduleRescue(log: @escaping (String) -> Void) {
        rescueTask?.cancel()
        rescueTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(StrandedWindowRule.settleSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self, !self.reconfiguring else { return }
            Self.rescueStrandedWindows(log: log)
        }
    }

    /// Moves now any window of ours that is on no listed screen. Which windows
    /// those are is `RoomsWindows.toBringBack`: in Rooms, the kinds the table
    /// brings back; else all of the app's but macOS's own and the ones that fill
    /// a display, which the loops that own them place.
    @discardableResult
    static func rescueStrandedWindows(log: (String) -> Void) -> Int {
        let screens = NSScreen.screens.map {
            StrandedWindowRule.Screen(name: $0.localizedName, frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        let preferred = DisplayResolver.mainDisplayScreen().map {
            StrandedWindowRule.Screen(name: $0.localizedName, frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        return rescue(RoomsWindows.toBringBack(), screens: screens, preferred: preferred, log: log)
    }

    static func rescue(_ windows: [NSWindow], screens: [StrandedWindowRule.Screen],
                       preferred: StrandedWindowRule.Screen?, log: (String) -> Void) -> Int {
        guard !screens.isEmpty else { return 0 }
        var moved = 0
        for window in windows where window.isVisible && !window.isMiniaturized {
            if window.styleMask.contains(.fullScreen) { continue }
            guard let target = StrandedWindowRule.rescuedFrame(for: window.frame, screens: screens, preferred: preferred) else { continue }
            let before = window.frame
            window.setFrame(target, display: true)
            moved += 1
            log(StrandedWindowRule.logLine(windowTitle: window.title, frame: before, movedTo: target,
                                           onto: (preferred ?? screens[0]).name, screens: screens))
        }
        return moved
    }
}
