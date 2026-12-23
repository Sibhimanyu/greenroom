//
//  LabControlModeRules.swift
//
//  Control mode in a machine window (docs/specs/lab-machines.md, "The machine window"): whether taking control opens full
//  screen, when the keyboard goes to the tester and when it comes back (⌃⌥), the keys macOS keeps for itself (Send keys),
//  and Type text as key presses. Foundation only; tested in Lab/Tests/LabControlModeRulesTests.swift.
//
import Foundation

// MARK: Full screen or the window

enum LabControlOpens: String, CaseIterable, Identifiable {
    case fullScreen, window
    var id: String { rawValue }
    var title: String { self == .fullScreen ? "Full screen" : "The machine window" }
    static let key = "labControlOpens"

    /// Holding ⌥ while pressing Control does the other one.
    static func opensFullScreen(_ preference: LabControlOpens, optionHeld: Bool) -> Bool {
        (preference == .fullScreen) != optionHeld
    }
}

// MARK: Keyboard capture

/// Who has the keyboard while control is on. Captured: every key goes to the tester. ⌃⌥ pressed and released with nothing in
/// between, a click outside the screen, or the window losing focus gives it back to this Mac.
struct LabCaptureRules: Equatable {
    private(set) var captured = false
    /// ⌃⌥ are down and nothing else has happened since.
    private var armed = false

    enum Modifier: Hashable { case control, option, command, shift }
    enum Outcome: Equatable { case none, captured, released }

    static let chord: Set<Modifier> = [.control, .option]

    static func hint(machine: String) -> String {
        "Your keyboard goes to \(machine). Press \u{2303}\u{2325} to get it back. In full screen, hold Esc or press \u{2303}\u{2318}F to leave."
    }

    /// A click on the tester's picture. The click that captures is not sent on.
    mutating func clickedInside() -> Outcome {
        armed = false
        if captured { return .none }
        captured = true
        return .captured
    }

    mutating func release() -> Outcome {
        armed = false
        if !captured { return .none }
        captured = false
        return .released
    }

    /// A key or a mouse button: whatever is held now is a chord for the tester, not the release.
    mutating func used() { armed = false }

    mutating func flags(_ held: Set<Modifier>) -> Outcome {
        guard captured else { armed = false; return .none }
        if held == Self.chord { armed = true; return .none }
        guard armed else { return .none }
        // One of the two was let go (or something else was added, which is a chord).
        if held.isSubset(of: Self.chord) { return release() }
        armed = false
        return .none
    }
}

// MARK: Send keys

/// The chords macOS takes before an app sees them, sent as key events over the control channel.
enum LabSendKey: String, CaseIterable, Identifiable {
    case appSwitcher, spotlight, forceQuit, missionControl, lockScreen, screenshot, screenshotSelection
    // A Windows PC's own.
    case switchWindows, startMenu, taskManager, closeWindow
    var id: String { rawValue }

    /// The chords offered for a machine. The agent on Windows presses Ctrl for `command`, so a Mac chord would mean
    /// something else there.
    static func keys(for family: LabOSFamily) -> [LabSendKey] {
        LabPlatformCopy.isMacLike(family)
            ? [.appSwitcher, .spotlight, .forceQuit, .missionControl, .lockScreen, .screenshot, .screenshotSelection]
            : [.switchWindows, .startMenu, .taskManager, .closeWindow]
    }

    var title: String {
        switch self {
        case .appSwitcher: return "App switcher"
        case .spotlight: return "Spotlight"
        case .forceQuit: return "Force Quit"
        case .missionControl: return "Mission Control"
        case .lockScreen: return "Lock screen"
        case .screenshot: return "Screenshot"
        case .screenshotSelection: return "Screenshot a selection"
        case .switchWindows: return "Switch windows"
        case .startMenu: return "Start menu"
        case .taskManager: return "Task Manager"
        case .closeWindow: return "Close window"
        }
    }

    var symbols: String {
        switch self {
        case .appSwitcher: return "\u{2318}Tab"
        case .spotlight: return "\u{2318}Space"
        case .forceQuit: return "\u{2325}\u{2318}Esc"
        case .missionControl: return "\u{2303}\u{2191}"
        case .lockScreen: return "\u{2303}\u{2318}Q"
        case .screenshot: return "\u{2318}\u{21E7}3"
        case .screenshotSelection: return "\u{2318}\u{21E7}4"
        case .switchWindows: return "Alt+Tab"
        case .startMenu: return "Ctrl+Esc"
        case .taskManager: return "Ctrl+Shift+Esc"
        case .closeWindow: return "Alt+F4"
        }
    }

    /// The wire's key name and modifier names (PROTOCOL.md 6.7).
    var stroke: LabKeyStroke {
        switch self {
        case .appSwitcher: return LabKeyStroke("Tab", ["command"])
        case .spotlight: return LabKeyStroke("Space", ["command"])
        case .forceQuit: return LabKeyStroke("Escape", ["alt", "command"])
        case .missionControl: return LabKeyStroke("ArrowUp", ["control"])
        case .lockScreen: return LabKeyStroke("q", ["control", "command"])
        case .screenshot: return LabKeyStroke("3", ["shift", "command"])
        case .screenshotSelection: return LabKeyStroke("4", ["shift", "command"])
        case .switchWindows: return LabKeyStroke("Tab", ["alt"])
        case .startMenu: return LabKeyStroke("Escape", ["control"])
        case .taskManager: return LabKeyStroke("Escape", ["control", "shift"])
        case .closeWindow: return LabKeyStroke("F4", ["alt"])
        }
    }
}

struct LabKeyStroke: Equatable {
    var name: String
    var modifiers: [String]
    init(_ name: String, _ modifiers: [String] = []) { self.name = name; self.modifiers = modifiers }
}

// MARK: Type text

/// The protocol carries key names, not characters, so Type text presses the keys of a US keyboard. What that keyboard cannot
/// type is named instead of being silently dropped.
enum LabTypeRules {
    static let maxLength = 2000

    private static let plain = "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./`"
    private static let shifted: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
    ]

    static func stroke(for c: Character) -> LabKeyStroke? {
        if c == " " { return LabKeyStroke("Space") }
        if c == "\n" || c == "\r\n" || c == "\r" { return LabKeyStroke("Return") }
        if c == "\t" { return LabKeyStroke("Tab") }
        if plain.contains(c) { return LabKeyStroke(String(c)) }
        if c.isASCII, c.isUppercase { return LabKeyStroke(c.lowercased(), ["shift"]) }
        if let base = shifted[c] { return LabKeyStroke(String(base), ["shift"]) }
        return nil
    }

    static func strokes(for text: String) -> (strokes: [LabKeyStroke], unsupported: [Character]) {
        var out: [LabKeyStroke] = [], missing: [Character] = []
        for c in text {
            if let s = stroke(for: c) { out.append(s) } else if !missing.contains(c) { missing.append(c) }
        }
        return (out, missing)
    }

    /// Why Send is dimmed, nil when the text can be typed whole.
    static func blockReason(_ text: String) -> String? {
        if text.isEmpty { return "Type something first." }
        if text.count > maxLength { return "Use \(maxLength) characters or fewer." }
        let missing = strokes(for: text).unsupported
        return missing.isEmpty ? nil : "These cannot be typed as keys: \(missing.map(String.init).joined(separator: " "))"
    }
}
