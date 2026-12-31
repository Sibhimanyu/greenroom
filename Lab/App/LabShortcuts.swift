//
//  LabShortcuts.swift
//
//  Every key Lab answers to, in one table: the menu bar takes its key equivalents from it, Help ▸ Keyboard Shortcuts draws
//  it (`LabShortcutsView.swift`) and the "Keys" section of docs/specs/lab-ux.md is its `markdown()`.
//  `Lab/Tests/LabShortcutsTests.swift` holds the three together and finds two meanings for one key.
//  Add a key here first.
//
import SwiftUI

/// One key with its modifiers. `key` is a lower-case character, or a name from `LabChord.names`.
struct LabChord: Hashable {
    enum Modifier: Int, CaseIterable, Comparable {
        case control, option, shift, command
        static func < (a: Modifier, b: Modifier) -> Bool { a.rawValue < b.rawValue }
        var symbol: String { ["\u{2303}", "\u{2325}", "\u{21E7}", "\u{2318}"][rawValue] }
        var word: String { ["Control", "Option", "Shift", "Command"][rawValue] }
    }

    var key: String
    var modifiers: Set<Modifier> = []

    static let names: [String: (cap: String, word: String)] = [
        "space": ("Space", "Space"), "return": ("\u{21A9}", "Return"), "escape": ("Esc", "Escape"),
        "left": ("\u{2190}", "Left arrow"), "right": ("\u{2192}", "Right arrow"), "up": ("\u{2191}", "Up arrow"), "down": ("\u{2193}", "Down arrow"),
        "rightOption": ("right \u{2325}", "right Option"), "controlOption": ("\u{2303}\u{2325}", "Control Option"),
    ]

    /// "⌃⌘F".
    var cap: String { modifiers.sorted().map(\.symbol).joined() + (Self.names[key]?.cap ?? key.uppercased()) }
    /// What VoiceOver says.
    var spoken: String {
        let last: String
        switch key {
        case ".": last = "Period"
        case "/": last = "Slash"
        case ",": last = "Comma"
        case "[": last = "Left bracket"
        default: last = Self.names[key]?.word ?? key.uppercased()
        }
        return (modifiers.sorted().map(\.word) + [last]).joined(separator: " ")
    }

    /// For `.keyboardShortcut`. Only for keys a menu or button can hold (a character, or Return and Escape).
    var keyboardShortcut: KeyboardShortcut {
        var flags: EventModifiers = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        let equivalent: KeyEquivalent = key == "return" ? .return : key == "escape" ? .escape : KeyEquivalent(Character(key))
        return KeyboardShortcut(equivalent, modifiers: flags)
    }
}

/// Where a key is heard. Two rows may share a key only when these sets do not meet.
enum LabPlace: CaseIterable {
    case grid, sessionList, player, machine, drawing, inControl, fullScreen, fullScreenControl

    /// Every place a menu key works. With the keyboard captured (`inControl`, `fullScreenControl`) keys go to the tester.
    static let menus: Set<LabPlace> = [.grid, .sessionList, .player, .machine, .drawing, .fullScreen]
    static let mainWindow: Set<LabPlace> = [.grid, .sessionList, .player]
}

/// The headings of the Keyboard Shortcuts window and of the docs table.
enum LabShortcutGroup: String, CaseIterable {
    case everywhere = "Everywhere"
    case recording = "Recording"
    case grid = "Machines grid"
    case machine = "Machine window"
    case drawing = "While drawing"
    case fullScreen = "Full screen"
    case player = "Session player"

    /// A line under the heading.
    var note: String? {
        switch self {
        case .recording: return "Tags work while a take runs and you are not typing."
        case .everywhere: return "Right \u{2325} does not talk while you type or a machine has your keyboard."
        case .machine: return "While you control a machine, your keys go to it."
        case .fullScreen: return "While you control a machine, use Talk and Listen in the bar at the top."
        case .grid, .drawing, .player: return nil
        }
    }
}

struct LabShortcut: Identifiable {
    let id: String
    let group: LabShortcutGroup
    let title: String
    /// Any of these does it.
    let chords: [LabChord]
    /// "Hold" before the key: it works while the key is down.
    var hold = false
    let places: Set<LabPlace>

    var keyboard: KeyboardShortcut { chords[0].keyboardShortcut }
    /// "Space or K", for tooltips and the docs.
    var keys: String {
        // "⌘1 to ⌘9": a numbered run is not spelled out.
        if let run = numberRun { return "\(run.first.cap) to \(run.last.cap)" }
        return (hold ? "Hold " : "") + chords.map(\.cap).joined(separator: chords.count > 2 ? " " : " or ")
    }
    var spokenKeys: String {
        if let run = numberRun { return "\(run.first.spoken) to \(run.last.spoken)" }
        return (hold ? "Hold " : "") + chords.map(\.spoken).joined(separator: " or ")
    }

    private var numberRun: (first: LabChord, last: LabChord)? {
        guard chords.count > 4, !chords[0].modifiers.isEmpty, let first = chords.first, let last = chords.last else { return nil }
        return (first, last)
    }
}

private func key(_ k: String, _ modifiers: LabChord.Modifier...) -> LabChord { LabChord(key: k, modifiers: Set(modifiers)) }

enum LabShortcuts {
    // MARK: Everywhere
    static let help = LabShortcut(id: "help", group: .everywhere, title: "Keyboard shortcuts", chords: [key("/", .command)], places: LabPlace.menus)
    static let addMachine = LabShortcut(id: "addMachine", group: .everywhere, title: "Add a machine", chords: [key("n", .command)], places: LabPlace.menus)
    static let search = LabShortcut(id: "search", group: .everywhere, title: "Search, in the main window", chords: [key("f", .command)], places: LabPlace.mainWindow)
    static let talk = LabShortcut(id: "talk", group: .everywhere, title: "Talk to the selected machines, or all", chords: [key("rightOption")], hold: true,
                                  places: [.grid, .sessionList, .player, .machine, .drawing, .fullScreen])
    static let settings = LabShortcut(id: "settings", group: .everywhere, title: "Settings", chords: [key(",", .command)], places: LabPlace.menus)

    // MARK: Recording
    static let recordAll = LabShortcut(id: "recordAll", group: .recording, title: "Record all machines", chords: [key("r", .command)], places: LabPlace.menus)
    static let pause = LabShortcut(id: "pause", group: .recording, title: "Pause or resume", chords: [key("p", .command)], places: LabPlace.menus)
    static let stop = LabShortcut(id: "stop", group: .recording, title: "Stop", chords: [key(".", .command)], places: LabPlace.menus)
    static let section = LabShortcut(id: "section", group: .recording, title: "Add a section to the recording", chords: [key("return", .command)],
                                  places: [.machine, .drawing, .fullScreen])
    static let tags = LabShortcut(id: "tags", group: .recording, title: "Tag this moment: " + LabTag.named.map(\.defaultName).joined(separator: ", "),
                                  chords: LabTag.named.map { key($0.keyLabel) }, places: LabPlace.menus)
    static let mark = LabShortcut(id: "mark", group: .recording, title: "Mark a moment with no tag", chords: [key(LabTag.moment.keyLabel)], places: LabPlace.menus)

    // MARK: Machines grid
    static let gridMove = LabShortcut(id: "gridMove", group: .grid, title: "Move between machines", chords: [key("left"), key("right"), key("up"), key("down")], places: [.grid])
    static let gridExtend = LabShortcut(id: "gridExtend", group: .grid, title: "Add to the selection",
                                        chords: [key("left", .shift), key("right", .shift), key("up", .shift), key("down", .shift)], places: [.grid])
    static let selectAll = LabShortcut(id: "selectAll", group: .grid, title: "Select all", chords: [key("a", .command)], places: [.grid])
    static let openMachine = LabShortcut(id: "openMachine", group: .grid, title: "Open its window", chords: [key("return")], places: [.grid])
    static let quickLook = LabShortcut(id: "quickLook", group: .grid, title: "Quick Look", chords: [key("space")], places: [.grid])
    static let clearSelection = LabShortcut(id: "clearSelection", group: .grid, title: "Close Quick Look, then clear the selection", chords: [key("escape")], places: [.grid])

    // MARK: Machine window
    static let talkMachine = LabShortcut(id: "talkMachine", group: .machine, title: "Talk to this machine", chords: [key("space")], hold: true, places: [.machine])
    static let listen = LabShortcut(id: "listen", group: .machine, title: "Listen, or stop listening", chords: [key("m")], places: [.machine])
    static let draw = LabShortcut(id: "draw", group: .machine, title: "Draw on its screen", chords: [key("d")], places: [.machine])
    static let pointer = LabShortcut(id: "pointer", group: .machine, title: "Point at its screen", chords: [key("p")], places: [.machine])
    static let fullScreen = LabShortcut(id: "fullScreen", group: .machine, title: "Full screen, in and out", chords: [key("f", .control, .command)],
                                        places: [.machine, .drawing, .inControl, .fullScreen, .fullScreenControl])
    static let inspector = LabShortcut(id: "inspector", group: .machine, title: "Show or hide the inspector", chords: [key("i", .option, .command)],
                                       places: [.machine, .drawing])
    static let releaseKeyboard = LabShortcut(id: "releaseKeyboard", group: .machine, title: "In control: take your keyboard back",
                                             chords: [key("controlOption")], places: [.inControl, .fullScreenControl])
    /// Also heard while that drawing runs, to end it.
    static let drawInControl = LabShortcut(id: "drawInControl", group: .machine, title: "In control: draw on its screen, or stop",
                                           chords: [key("d", .shift, .command)], places: [.drawing, .inControl, .fullScreenControl])

    // MARK: While drawing
    static let drawTools = LabShortcut(id: "drawTools", group: .drawing, title: "Pen, highlighter, arrow, eraser",
                                       chords: [key("p"), key("h"), key("a"), key("e")], places: [.drawing])
    static let drawRest = LabShortcut(id: "drawRest", group: .drawing, title: "Put the pen down", chords: [key("v")], places: [.drawing])
    static let drawUndo = LabShortcut(id: "drawUndo", group: .drawing, title: "Undo", chords: [key("z", .command)], places: [.drawing])
    static let drawDone = LabShortcut(id: "drawDone", group: .drawing, title: "Finish and clear the marks", chords: [key("escape")], places: [.drawing])

    // MARK: Full screen
    static let leaveFullScreen = LabShortcut(id: "leaveFullScreen", group: .fullScreen, title: "Leave full screen", chords: [key("escape")], hold: true,
                                             places: [.fullScreen, .fullScreenControl])
    static let fullScreenTalk = LabShortcut(id: "fullScreenTalk", group: .fullScreen, title: "Talk to this machine, while viewing", chords: [key("space")], hold: true, places: [.fullScreen])
    static let fullScreenListen = LabShortcut(id: "fullScreenListen", group: .fullScreen, title: "Listen, or stop listening, while viewing", chords: [key("m")], places: [.fullScreen])
    static let fullScreenPointer = LabShortcut(id: "fullScreenPointer", group: .fullScreen, title: "Point at its screen, while viewing", chords: [key("p")], places: [.fullScreen])
    static let fullScreenDraw = LabShortcut(id: "fullScreenDraw", group: .fullScreen, title: "Draw on its screen, while viewing", chords: [key("d")], places: [.fullScreen])

    // MARK: Session player
    static let playPause = LabShortcut(id: "playPause", group: .player, title: "Play or pause", chords: [key("space"), key("k")], places: [.player])
    static let skipBack = LabShortcut(id: "skipBack", group: .player, title: "Back 5 seconds", chords: [key("j")], places: [.player])
    static let skipForward = LabShortcut(id: "skipForward", group: .player, title: "Forward 5 seconds", chords: [key("l")], places: [.player])
    static let previousMoment = LabShortcut(id: "previousMoment", group: .player, title: "Previous moment", chords: [key("left")], places: [.player])
    static let nextMoment = LabShortcut(id: "nextMoment", group: .player, title: "Next moment", chords: [key("right")], places: [.player])
    static let stepSecond = LabShortcut(id: "stepSecond", group: .player, title: "Step 1 second", chords: [key("left", .shift), key("right", .shift)], places: [.player])
    /// ⌘1 to ⌘9, in the switcher's order. The arrows are the moments'.
    static let tester = LabShortcut(id: "tester", group: .player, title: "Show that tester, in the switcher's order",
                                    chords: (1...9).map { key("\($0)", .command) }, places: [.player])
    static let backToSessions = LabShortcut(id: "backToSessions", group: .player, title: "Back to Sessions", chords: [key("[", .command), key("escape")], places: [.player])

    static let all: [LabShortcut] = [
        help, addMachine, search, talk, settings,
        recordAll, pause, stop, section, tags, mark,
        gridMove, gridExtend, selectAll, openMachine, quickLook, clearSelection,
        talkMachine, listen, draw, pointer, fullScreen, inspector, releaseKeyboard, drawInControl,
        drawTools, drawRest, drawUndo, drawDone,
        leaveFullScreen, fullScreenTalk, fullScreenListen, fullScreenPointer, fullScreenDraw,
        playPause, skipBack, skipForward, previousMoment, nextMoment, stepSecond, tester, backToSessions,
    ]

    static func rows(_ group: LabShortcutGroup) -> [LabShortcut] { all.filter { $0.group == group } }

    /// macOS's own: quit, close, minimise, hide. Lab never takes these.
    static let system: Set<LabChord> = [key("q", .command), key("w", .command), key("m", .command), key("h", .command), key("h", .option, .command)]

    /// Pairs of rows that would hear the same key in the same place and mean different things.
    static func conflicts(in rows: [LabShortcut] = all) -> [String] {
        var found: [String] = []
        for (i, a) in rows.enumerated() {
            for b in rows.dropFirst(i + 1) where a.title != b.title && !a.places.isDisjoint(with: b.places) {
                // A key that is held and the same key pressed are still one key.
                for chord in Set(a.chords).intersection(b.chords) { found.append("\(chord.cap): \(a.id) and \(b.id)") }
            }
        }
        return found
    }

    /// The bare keys of a machine window.
    enum MachineKey: Equatable { case talk, listen, draw, pointer }

    static func machineKey(_ characters: String) -> MachineKey? {
        let typed = characters == " " ? "space" : characters.lowercased()
        let rows: [(LabShortcut, MachineKey)] = [(talkMachine, .talk), (listen, .listen), (draw, .draw), (pointer, .pointer)]
        return rows.first { $0.0.chords.contains(LabChord(key: typed)) }?.1
    }

    /// The "Keys" section of docs/specs/lab-ux.md.
    static func markdown() -> String {
        var lines: [String] = []
        for group in LabShortcutGroup.allCases {
            lines += ["### \(group.rawValue)", ""]
            if let note = group.note { lines += [note, ""] }
            lines += ["| Keys | What it does |", "|---|---|"]
            lines += rows(group).map { "| \($0.keys) | \($0.title) |" }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}
