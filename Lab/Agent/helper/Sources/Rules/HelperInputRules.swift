//
//  HelperInputRules.swift
//
//  The pure rules of input on the tester's device: which keys are logged and under what name, how a global point
//  becomes a 0..1 point on the captured display, and how the control room's `control.*` messages become CGEvents
//  to post (as plain values, so the mapping is testable without posting anything).
//
//  The privacy rule is Greenroom's own, copied from App/Recording/InputEventTracker.swift (`recordKey` / `display(for:)`,
//  owner's call 2026-11-13): shortcuts and special keys only, never plain typing, never while secure input is on
//  (password fields). The protocol says the same: "Keys: the key name only, never the typed text."
//
import CoreGraphics
import Foundation

enum HelperKeys {
    /// macOS virtual key code to the platform-neutral name used on the wire (PROTOCOL.md section 7).
    /// ANSI keyboard positions, the same ones Carbon's kVK_ANSI_* constants name.
    static let names: [CGKeyCode: String] = {
        var m: [CGKeyCode: String] = [
            0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
            16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l", 38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/",
            45: "n", 46: "m", 47: ".", 50: "`",
            36: "Return", 48: "Tab", 49: "Space", 51: "Backspace", 53: "Escape", 117: "Delete",
            115: "Home", 119: "End", 116: "PageUp", 121: "PageDown",
            123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        m[76] = "Return"   // keypad Enter
        return m
    }()

    static let codes: [String: CGKeyCode] = {
        var m: [String: CGKeyCode] = [:]
        for (code, name) in names.sorted(by: { $0.key < $1.key }) where m[name] == nil { m[name] = code }
        return m
    }()

    static func name(forCode code: CGKeyCode) -> String? { names[code] }
    static func code(forName name: String) -> CGKeyCode? { codes[name] ?? codes[name.lowercased()] }

    /// The wire names of the modifiers held in `flags`, in a fixed order.
    static func modifiers(from flags: CGEventFlags) -> [String] {
        var out: [String] = []
        if flags.contains(.maskShift) { out.append("shift") }
        if flags.contains(.maskControl) { out.append("control") }
        if flags.contains(.maskAlternate) { out.append("alt") }
        if flags.contains(.maskCommand) { out.append("command") }
        return out
    }

    static func flags(from modifiers: [String]) -> CGEventFlags {
        var f: CGEventFlags = []
        for m in modifiers {
            switch m {
            case "shift": f.insert(.maskShift)
            case "control": f.insert(.maskControl)
            case "alt": f.insert(.maskAlternate)
            case "command": f.insert(.maskCommand)
            default: break
            }
        }
        return f
    }

    /// Greenroom's rule (InputEventTracker): a key is logged if it is special (a name longer than one character:
    /// Return, arrows, F-keys, Escape) or a character with ⌘ or ⌃ held (a shortcut). Plain Space and Backspace are
    /// typing, so they need a modifier like the letters. Never while secure input is on.
    static func shouldLog(name: String, modifiers: [String], secureInputOn: Bool) -> Bool {
        guard !secureInputOn else { return false }
        let shortcut = modifiers.contains("command") || modifiers.contains("control")
        if shortcut { return true }
        if name == "Space" || name == "Backspace" { return false }
        return name.count > 1
    }
}

enum HelperInputRules {
    /// 0..1 on the display (top-left origin), nil if the point is not on it.
    static func unitPoint(global p: CGPoint, display: CGRect) -> (x: Double, y: Double)? {
        guard display.width > 0, display.height > 0, display.contains(p) else { return nil }
        return (Double((p.x - display.minX) / display.width), Double((p.y - display.minY) / display.height))
    }

    /// 0..1 to a global point (clamped onto the display).
    static func globalPoint(x: Double, y: Double, display: CGRect) -> CGPoint {
        let cx = min(1, max(0, x)), cy = min(1, max(0, y))
        // One point inside the far edge: CGEvent positions on the edge itself can land on the next display.
        return CGPoint(x: display.minX + min(CGFloat(cx) * display.width, display.width - 1), y: display.minY + min(CGFloat(cy) * display.height, display.height - 1))
    }

    /// Mouse moves are the noisiest input: at most one per `minInterval` seconds and `minDistance` (unit) apart.
    struct MoveThrottle {
        var minInterval = 0.1
        var minDistance = 0.004
        private var last: (t: Double, x: Double, y: Double)?
        mutating func accept(t: Double, x: Double, y: Double) -> Bool {
            if let l = last {
                if t - l.t < minInterval { return false }
                if hypot(x - l.x, y - l.y) < minDistance { return false }
            }
            last = (t, x, y)
            return true
        }
    }
}

/// A CGEvent to post, as a value.
enum InjectAction: Equatable {
    case move(CGPoint)
    case button(HostMouseButton, down: Bool, at: CGPoint, clickCount: Int, flags: CGEventFlags = [])
    /// The pointer moved with that button held: macOS wants a drag, not a move, or nothing is dragged.
    case drag(HostMouseButton, to: CGPoint, delta: CGSize, clickCount: Int, flags: CGEventFlags = [])
    /// Wheel deltas in lines, already in CGEvent's sense (positive wheel1 scrolls up).
    case scroll(at: CGPoint, wheelY: Int32, wheelX: Int32)
    case key(code: CGKeyCode, down: Bool, flags: CGEventFlags)
    /// Characters typed as themselves (`input.type_text`), whatever the keyboard layout.
    case unicode(String)
}

enum InjectRules {
    /// The CGEvents a `control.*` message means on a display, with nothing held before it.
    static func actions(for message: HostMessage, display: CGRect) -> [InjectAction] {
        var mouse = MouseState()
        return mouse.actions(for: message, display: display, now: 0, doubleClickInterval: 0)
    }

    /// Which buttons the control room holds down, and what its presses so far count to.
    struct MouseState {
        /// How far apart two presses may be and still be one double click.
        static let clickSlop: CGFloat = 5

        private struct Press {
            var clickCount: Int
            var flags: CGEventFlags
        }

        private var held: [HostMouseButton: Press] = [:]
        private var at = CGPoint.zero
        private var last: (button: HostMouseButton, at: CGPoint, time: Double, count: Int)?

        /// The CGEvents a `control.*` message means. Empty for anything else and for an unknown key name.
        mutating func actions(for message: HostMessage, display: CGRect, now: Double, doubleClickInterval: Double) -> [InjectAction] {
            switch message {
            case let .controlMove(x, y):
                return [move(to: HelperInputRules.globalPoint(x: x, y: y, display: display))]
            case let .controlClick(x, y, button, action, modifiers):
                let p = HelperInputRules.globalPoint(x: x, y: y, display: display)
                let flags = HelperKeys.flags(from: modifiers)
                var out: [InjectAction] = []
                if action != .up {
                    out.append(move(to: p))
                    out.append(press(button, at: p, flags: flags, now: now, interval: doubleClickInterval))
                }
                if action != .down {
                    // So that the last point of a drag counts.
                    if action == .up, held[button] != nil, p != at { out.append(move(to: p)) }
                    let count = held.removeValue(forKey: button)?.clickCount ?? 1
                    at = p
                    out.append(.button(button, down: false, at: p, clickCount: count, flags: flags))
                }
                return out
            case let .controlScroll(x, y, dx, dy):
                // The wire: positive dy scrolls down, positive dx right. CGEvent's wheels are the other way round.
                return [.scroll(at: HelperInputRules.globalPoint(x: x, y: y, display: display), wheelY: InjectRules.lines(-dy), wheelX: InjectRules.lines(-dx))]
            case let .controlKey(key, down, modifiers):
                guard let code = HelperKeys.code(forName: key) else { return [] }
                return [.key(code: code, down: down, flags: HelperKeys.flags(from: modifiers))]
            default:
                return []
            }
        }

        /// Lets go of every button still held, where the pointer is: control ended with one down.
        mutating func releaseAll() -> [InjectAction] {
            let out = [HostMouseButton.left, .right, .middle].compactMap { b in
                held[b].map { InjectAction.button(b, down: false, at: at, clickCount: $0.clickCount, flags: $0.flags) }
            }
            held = [:]
            last = nil
            return out
        }

        private mutating func move(to p: CGPoint) -> InjectAction {
            let delta = CGSize(width: p.x - at.x, height: p.y - at.y)
            at = p
            for button in [HostMouseButton.left, .right, .middle] {
                if let press = held[button] { return .drag(button, to: p, delta: delta, clickCount: press.clickCount, flags: press.flags) }
            }
            return .move(p)
        }

        private mutating func press(_ button: HostMouseButton, at p: CGPoint, flags: CGEventFlags, now: Double, interval: Double) -> InjectAction {
            var count = 1
            if let l = last, l.button == button, now - l.time <= interval, hypot(p.x - l.at.x, p.y - l.at.y) <= Self.clickSlop {
                count = l.count + 1
            }
            last = (button, p, now, count)
            held[button] = Press(clickCount: count, flags: flags)
            return .button(button, down: true, at: p, clickCount: count, flags: flags)
        }
    }

    private static func lines(_ v: Double) -> Int32 {
        guard v.isFinite else { return 0 }
        return Int32(max(-100, min(100, v.rounded())))
    }
}

/// When take control is allowed to act: only between `control.start` and `control.end`, and only once the helper has
/// said `control.started` (Accessibility granted). Input outside that pair is ignored (PROTOCOL.md section 7).
struct ControlGate: Equatable {
    private(set) var activeID: String?

    var isActive: Bool { activeID != nil }

    /// `trusted` is `AXIsProcessTrusted()`. Returns the message to relay to the host.
    mutating func start(controlID: String, trusted: Bool) -> HostMessage {
        guard trusted else {
            activeID = nil
            return .controlDenied(controlID: controlID, reason: "accessibility_not_granted")
        }
        activeID = controlID
        return .controlStarted(controlID: controlID)
    }

    mutating func end(controlID: String?) {
        if controlID == nil || controlID == activeID { activeID = nil }
    }

    mutating func endAll() { activeID = nil }
}
