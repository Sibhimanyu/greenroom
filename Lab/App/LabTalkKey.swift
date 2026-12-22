//
//  LabTalkKey.swift
//
//  Talking by press: the pure rules (a quick click latches, a longer hold is push to talk, the right ⌥ key holds to
//  talk) and the app's monitor for that key. The key is swallowed, so it never reaches a tester under take control.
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

    /// True: the right ⌥ went down. False: it came up. Nil: another key.
    static func rightOption(keyCode: UInt16, flags: UInt) -> Bool? {
        keyCode == rightOptionKeyCode ? flags & rightOptionBit != 0 : nil
    }

    /// What goes to a tester: without the Option the right key alone contributes.
    static func stripping(_ flags: UInt) -> UInt {
        guard flags & rightOptionBit != 0, flags & leftOptionBit == 0 else { return flags }
        return flags & ~(rightOptionBit | NSEvent.ModifierFlags.option.rawValue)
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

    private final class Targets { let ids: () -> [String]; init(_ ids: @escaping () -> [String]) { self.ids = ids } }

    /// The machines a press means while `window` is key.
    func register(_ window: NSWindow, targets: @escaping () -> [String]) { windows.setObject(Targets(targets), forKey: window) }

    func install(_ fleet: LabControlRoomModel) {
        self.fleet = fleet
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            let code = event.keyCode, flags = event.modifierFlags.rawValue, window = event.window
            let used = MainActor.assumeIsolated { LabTalkKey.shared.key(code, flags: flags, window: window ?? NSApp.keyWindow) }
            return used ? nil : event
        }
        // The key-up goes elsewhere once the app or the window loses focus.
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { LabTalkKey.shared.fleet?.talkUp(.key, cancelled: true) }
            })
        }
    }

    /// True: the event was the talk key's and goes no further.
    func key(_ code: UInt16, flags: UInt, window: NSWindow?) -> Bool {
        guard let down = LabTalkKeyRules.rightOption(keyCode: code, flags: flags), let fleet, let window,
              let targets = windows.object(forKey: window) else { return false }
        if down { fleet.talkDown(targets.ids(), source: .key) } else { fleet.talkUp(.key) }
        return true
    }
}
