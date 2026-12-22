//
//  LabTalkKey.swift
//
//  Talking by press: the pure rules (a quick click latches, a longer hold is push to talk, the right ⌥ key holds to
//  talk) and the app's monitor for that key. Right ⌥ also types special characters, so it talks only after it has been
//  held ALONE for `LabTalkKeyRules.holdDelay`, and not at all while a text field or a tester has the keyboard; any other key or a mouse button makes it an ordinary chord. Nothing is
//  swallowed: every keystroke reaches the app (and, under take control, the tester) as typed.
//
import AppKit

/// How a talk control was pressed.
enum LabTalkSource: Equatable { case pointer, key }

struct LabTalkPress: Equatable {
    /// A click shorter than this latches talk on.
    static let latchUnder = 0.3

    enum State: Equatable {
        case idle
        case holding(LabTalkSource, since: Double)
        case latched
        /// The click that ends a latched talk is still down.
        case stopping
    }
    enum Act: Equatable { case none, begin, end }

    private(set) var state = State.idle

    var isLatched: Bool { state == .latched }

    mutating func down(_ source: LabTalkSource, at now: Double) -> Act {
        switch state {
        case .idle, .stopping: state = .holding(source, since: now); return .begin
        case .latched:
            guard source == .pointer else { return .none }
            state = .stopping
            return .end
        case .holding: return .none
        }
    }

    /// `cancelled`: the pointer was dragged off, or the window lost focus. Such a press never latches.
    mutating func up(_ source: LabTalkSource, at now: Double, cancelled: Bool = false) -> Act {
        switch state {
        case .holding(let by, let since) where by == source:
            if source == .pointer, !cancelled, now - since < Self.latchUnder { state = .latched; return .none }
            state = .idle
            return .end
        case .stopping where source == .pointer: state = .idle; return .none
        default: return .none
        }
    }

    mutating func reset() { state = .idle }
}

enum LabTalkKeyRules {
    static let rightOptionKeyCode: UInt16 = 61
    /// The device-dependent bits of `NSEvent.modifierFlags.rawValue` (IOKit's NX_DEVICE…KEYMASK).
    static let leftOptionBit: UInt = 0x20, rightOptionBit: UInt = 0x40
    /// How long right ⌥ is held alone before it means Talk.
    static let holdDelay: TimeInterval = 0.4

    /// True: the right ⌥ went down. False: it came up. Nil: another key.
    static func rightOption(keyCode: UInt16, flags: UInt) -> Bool? {
        keyCode == rightOptionKeyCode ? flags & rightOptionBit != 0 : nil
    }

    /// True: what is typed belongs to a text field or to a tester whose keyboard is captured. Right ⌥ is then only a key
    /// (it types characters like ©), never Talk.
    @MainActor static func typingElsewhere(_ responder: NSResponder?) -> Bool {
        responder is NSText || (responder as? LabControlCaptureView)?.isCaptured == true
    }

    /// Right ⌥ and nothing else is held (Caps Lock does not count).
    static func isAlone(flags: UInt) -> Bool {
        let others = NSEvent.ModifierFlags([.shift, .control, .command, .function]).rawValue
        return flags & others == 0 && flags & leftOptionBit == 0
    }
}

/// Right ⌥ going down, waiting, talking: what each event means. Pure; `LabTalkKey` does the timing.
struct LabTalkHold: Equatable {
    enum State: Equatable { case idle, waiting, talking }
    enum Act: Equatable {
        case none
        /// Start the `holdDelay` clock.
        case arm
        /// The clock is not wanted any more: nothing was said, nothing is to be stopped.
        case disarm
        case begin, end
    }
    private(set) var state = State.idle

    /// A `flagsChanged` event.
    mutating func flags(keyCode: UInt16, flags: UInt) -> Act {
        if LabTalkKeyRules.rightOption(keyCode: keyCode, flags: flags) == false { return release() }
        if state != .idle { return LabTalkKeyRules.isAlone(flags: flags) ? .none : release() }
        guard LabTalkKeyRules.rightOption(keyCode: keyCode, flags: flags) == true, LabTalkKeyRules.isAlone(flags: flags) else { return .none }
        state = .waiting
        return .arm
    }

    /// A key went down: what is held is a chord, not Talk.
    mutating func otherKey() -> Act { release() }

    /// A mouse button: before talk has begun it is an ⌥-click; once talking, clicking around carries on.
    mutating func mouseDown() -> Act { state == .waiting ? release() : .none }

    /// The `holdDelay` clock ran out.
    mutating func elapsed() -> Act {
        guard state == .waiting else { return .none }
        state = .talking
        return .begin
    }

    /// The key came up, or the window or app lost focus.
    mutating func release() -> Act {
        defer { state = .idle }
        switch state {
        case .idle: return .none
        case .waiting: return .disarm
        case .talking: return .end
        }
    }
}

/// Holding the right ⌥ talks to whatever the key window is about.
@MainActor
final class LabTalkKey {
    static let shared = LabTalkKey()

    private weak var fleet: LabControlRoomModel?
    private let windows = NSMapTable<NSWindow, Targets>.weakToStrongObjects()
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private(set) var hold = LabTalkHold()
    private var timer: DispatchWorkItem?
    /// Whom the armed press will talk to.
    private var armedIDs: [String] = []
    /// Tests shorten it.
    var holdDelay = LabTalkKeyRules.holdDelay

    private final class Targets { let ids: () -> [String]; init(_ ids: @escaping () -> [String]) { self.ids = ids } }

    /// The machines a press means while `window` is key.
    func register(_ window: NSWindow, targets: @escaping () -> [String]) { windows.setObject(Targets(targets), forKey: window) }

    func install(_ fleet: LabControlRoomModel) {
        cancel()
        self.fleet = fleet
        guard monitor == nil else { return }
        // Watches only: the event always goes on.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
            let type = event.type, code = event.type == .flagsChanged || event.type == .keyDown ? event.keyCode : 0
            let flags = event.modifierFlags.rawValue, window = event.window
            MainActor.assumeIsolated { LabTalkKey.shared.event(type, code: code, flags: flags, window: window ?? NSApp.keyWindow) }
            return event
        }
        // The key-up goes elsewhere once the app or the window loses focus.
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { LabTalkKey.shared.cancel() }
            })
        }
    }

    func event(_ type: NSEvent.EventType, code: UInt16, flags: UInt, window: NSWindow?) {
        switch type {
        case .flagsChanged:
            // A window with nobody to talk to never arms; the release is acted on wherever it lands.
            let targets = window.flatMap { windows.object(forKey: $0) }
            if LabTalkKeyRules.rightOption(keyCode: code, flags: flags) == true,
               targets == nil || LabTalkKeyRules.typingElsewhere(window?.firstResponder) { return }
            let act = hold.flags(keyCode: code, flags: flags)
            if act == .arm { armedIDs = targets?.ids() ?? [] }
            perform(act)
        case .keyDown: perform(hold.otherKey())
        default: perform(hold.mouseDown())
        }
    }

    func cancel() { perform(hold.release()) }

    private func perform(_ act: LabTalkHold.Act) {
        switch act {
        case .none: break
        case .arm:
            timer?.cancel()
            let item = DispatchWorkItem { MainActor.assumeIsolated { let key = LabTalkKey.shared; key.perform(key.hold.elapsed()) } }
            timer = item
            DispatchQueue.main.asyncAfter(deadline: .now() + holdDelay, execute: item)
        case .disarm:
            timer?.cancel(); timer = nil
        case .begin: fleet?.talkDown(armedIDs, source: .key)
        case .end: fleet?.talkUp(.key)
        }
    }
}
