//
//  LabShortcutRules.swift
//
//  Every action in a running session has a key (docs/specs/lab-ux.md, "Keyboard", principle LX4), and all of them are in the
//  menu bar under Session with their states. The map, the words ("Take Control" / "Give Control Back") and the reasons
//  (why a command is dimmed) live here as pure data, so the menu, the buttons and the tests read one table. Keys that
//  would swallow typing (M, D, Space) are not menu key equivalents: they are handled by the room itself and listed in the
//  menu's titles. Pure: Foundation only; tested in Lab/Tests/LabShortcutRulesTests.swift.
//
import Foundation

enum LabKey: Equatable {
    case character(String)
    case rightArrow, upArrow, downArrow, leftArrow
    case space, escape

    var symbol: String {
        switch self {
        case .character(let c): return c.uppercased()
        case .rightArrow: return "\u{2192}"
        case .leftArrow: return "\u{2190}"
        case .upArrow: return "\u{2191}"
        case .downArrow: return "\u{2193}"
        case .space: return "Space"
        case .escape: return "Esc"
        }
    }
}

struct LabModifiers: OptionSet, Equatable, Hashable {
    let rawValue: Int
    static let command = LabModifiers(rawValue: 1)
    static let shift = LabModifiers(rawValue: 2)
    static let option = LabModifiers(rawValue: 4)
    static let control = LabModifiers(rawValue: 8)

    var symbols: String {
        (contains(.control) ? "\u{2303}" : "") + (contains(.option) ? "\u{2325}" : "") + (contains(.shift) ? "\u{21E7}" : "") + (contains(.command) ? "\u{2318}" : "")
    }
}

struct LabChord: Equatable, Hashable {
    var key: String
    var modifiers: LabModifiers
    /// Display only: the key as a LabKey, not hashable-friendly.
    var labKey: LabKey

    static func == (a: LabChord, b: LabChord) -> Bool { a.key == b.key && a.modifiers == b.modifiers }
    func hash(into h: inout Hasher) { h.combine(key); h.combine(modifiers) }

    init(_ key: LabKey, _ modifiers: LabModifiers = []) {
        self.labKey = key
        self.modifiers = modifiers
        switch key {
        case .character(let c): self.key = c.lowercased()
        case .rightArrow: self.key = "right"
        case .leftArrow: self.key = "left"
        case .upArrow: self.key = "up"
        case .downArrow: self.key = "down"
        case .space: self.key = "space"
        case .escape: self.key = "escape"
        }
    }

    /// "\u{2318}R", "\u{2325}Space", "Esc".
    var display: String { modifiers.symbols + labKey.symbol }
}

enum LabCommand: String, CaseIterable, Identifiable {
    case newSession, record, pause, stop
    case focus1, focus2, focus3, focus4, backToGrid
    case talkFocused, talkAll, listen, draw, note, control, fullScreen, endSession

    var id: String { rawValue }

    /// The key, nil for an action with none.
    var chord: LabChord? {
        switch self {
        case .newSession: return LabChord(.character("n"), .command)
        case .record: return LabChord(.character("r"), .command)
        case .pause: return LabChord(.character("p"), .command)
        case .stop: return LabChord(.character("."), .command)
        case .focus1: return LabChord(.character("1"), .command)
        case .focus2: return LabChord(.character("2"), .command)
        case .focus3: return LabChord(.character("3"), .command)
        case .focus4: return LabChord(.character("4"), .command)
        case .backToGrid: return LabChord(.character("0"), .command)
        case .talkFocused: return LabChord(.space)
        case .talkAll: return LabChord(.space, .option)
        case .listen: return LabChord(.character("m"))
        case .draw: return LabChord(.character("d"))
        case .note: return LabChord(.character("l"), .command)
        case .control: return LabChord(.character("c"), [.command, .shift])
        case .fullScreen: return LabChord(.character("f"), [.control, .command])
        case .endSession: return nil
        }
    }

    /// Held, not pressed: push to talk.
    var isHold: Bool { self == .talkFocused || self == .talkAll }

    /// A real menu key equivalent: has ⌘, so it cannot swallow typing. The others are the room's own key handling.
    var isMenuKey: Bool { chord?.modifiers.contains(.command) == true }

    /// Esc also goes back to the grid.
    static let backAlso = LabChord(.escape)

    var focusDigit: Int? {
        switch self { case .focus1: return 1; case .focus2: return 2; case .focus3: return 3; case .focus4: return 4; default: return nil }
    }
}

/// What the menu and buttons need to know to word a command and say why it is dimmed.
struct LabCommandContext: Equatable {
    var state: LabTakeState = .idle
    var readyDevices = 0
    var totalDevices = 0
    var testerLabels: [String] = []
    /// The focused tile, nil in the grid.
    var focusedIndex: Int?
    var focusedConnected = false
    var focusedHasScreen = false
    var focusedListening = true
    var focusedInControl = false
    /// Some tile is in control right now (full screen is about that one, focused or not).
    var controlling = false
    var focusedDrawing = false
    /// A control room is open (Live).
    var roomOpen = true

    var focusedLabel: String? { focusedIndex.flatMap { testerLabels.indices.contains($0) ? testerLabels[$0] : nil } }
}

enum LabShortcutRules {
    static func title(_ command: LabCommand, _ c: LabCommandContext) -> String {
        switch command {
        case .newSession: return "New Session\u{2026}"
        case .record: return "Record"
        case .pause: return c.state == .paused ? "Resume" : "Pause"
        case .stop: return "Stop"
        case .focus1, .focus2, .focus3, .focus4:
            let i = (command.focusDigit ?? 1) - 1
            return "Focus " + (c.testerLabels.indices.contains(i) ? c.testerLabels[i] : "Tester \(i + 1)")
        case .backToGrid: return "Back to All Testers"
        case .talkFocused: return "Talk to " + (c.focusedLabel ?? "the Focused Tester") + " (hold)"
        case .talkAll: return "Talk to All (hold)"
        case .listen: return c.focusedListening ? "Stop Listening" + suffix(c) : "Listen" + suffix(c)
        case .draw: return c.focusedDrawing ? "Close Drawing Tools" : "Draw on " + (c.focusedLabel ?? "the Focused Tester")
        case .note: return "Write a Note"
        case .control: return c.focusedInControl ? "Give Control Back" : "Take Control" + suffix(c)
        case .fullScreen: return "Full Screen" + suffix(c)
        case .endSession: return "End Session"
        }
    }

    private static func suffix(_ c: LabCommandContext) -> String { c.focusedLabel.map { " of \($0)" } ?? "" }

    /// Why a command cannot run now, nil when it can. The same function the buttons ask.
    static func reason(_ command: LabCommand, _ c: LabCommandContext) -> String? {
        switch command {
        case .newSession:
            return c.state.isRunning ? "Stop the take first. A take in progress keeps running until it is stopped." : nil
        case .record:
            guard c.roomOpen else { return noRoom }
            return LabConsoleRules.recordBlockReason(state: c.state, readyDevices: c.readyDevices, totalDevices: c.totalDevices)
        case .pause:
            guard c.roomOpen else { return noRoom }
            return c.state.isRunning ? nil : "There is no take to pause. Press Record first."
        case .stop:
            guard c.roomOpen else { return noRoom }
            return c.state.isRunning ? nil : "There is no take to stop."
        case .focus1, .focus2, .focus3, .focus4:
            guard c.roomOpen else { return noRoom }
            let i = (command.focusDigit ?? 1) - 1
            return c.testerLabels.indices.contains(i) ? nil : "This session has no tester \(i + 1)."
        case .backToGrid:
            guard c.roomOpen else { return noRoom }
            return c.focusedIndex == nil ? "Every tester is already showing." : nil
        case .talkAll:
            guard c.roomOpen else { return noRoom }
            return c.readyDevices == 0 ? "No device is connected." : nil
        case .talkFocused:
            return needsFocus(c) ?? (c.focusedConnected ? nil : "\(c.focusedLabel ?? "That tester")\u{2019}s device is not connected.")
        case .listen:
            return needsFocus(c)
        case .draw:
            return needsFocus(c) ?? (c.focusedHasScreen ? nil : "There is no picture to draw on yet.")
        case .control:
            return needsFocus(c) ?? (!c.focusedConnected ? "\(c.focusedLabel ?? "That tester")\u{2019}s device is not connected."
                                     : c.focusedHasScreen || c.focusedInControl ? nil : "There is no picture to control yet.")
        case .fullScreen:
            guard c.roomOpen else { return noRoom }
            return c.controlling ? nil : "Take control of a tester\u{2019}s screen first."
        case .note:
            guard c.roomOpen else { return noRoom }
            return LabNoteRules.blockReason(state: c.state)
        case .endSession:
            guard c.roomOpen else { return noRoom }
            return c.state == .idle ? nil : "Stop the take first."
        }
    }

    static let noRoom = "No session is running. Start one with New Session."
    static let focusFirst = "Focus a tester first: double-click a tile, or press \u{2318}1 to \u{2318}4."

    private static func needsFocus(_ c: LabCommandContext) -> String? {
        guard c.roomOpen else { return noRoom }
        return c.focusedIndex == nil ? focusFirst : nil
    }

    /// The menu's order, with a divider after each group.
    static let menuGroups: [[LabCommand]] = [
        [.newSession, .endSession],
        [.record, .pause, .stop],
        [.focus1, .focus2, .focus3, .focus4, .backToGrid],
        [.talkFocused, .talkAll, .listen, .draw, .control, .fullScreen],
        [.note],
    ]
}
