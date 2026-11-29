//
//  EditorKeyRules.swift
//
//  The editor's keys as pure rules (Foundation only, Tests/EditorKeyRulesTests.swift,
//  docs/specs/editor-redesign.md R43 to R50): which press means what, the J / K / L
//  shuttle, previous / next edit, where a split may go and which piece X picks, and the
//  list the shortcut sheet shows. `EditorKeyMonitor` turns an NSEvent into a `EditorKeyPress`
//  and carries out the action; nothing here knows about AppKit.
//
import Foundation

/// What a key press does in the editor.
enum EditorKeyAction: Equatable {
    case undo, redo
    case zoomIn, zoomOut, fit
    case save, shortcuts
    case playPause
    /// Move the playhead by this many seconds (negative is back).
    case step(Double)
    case shuttle(ShuttleKey)
    case previousEdit, nextEdit
    /// Delete: remove the picked stretch, or the selected edit.
    case remove
    /// Esc: let go of the selection, a pending box or the crop.
    case dismiss
    case trimStart, trimEnd
    case pickStart, pickEnd
    case split, pickPiece
    /// Shift-B: arm the blur box.
    case blur
    /// H: hide the camera for the picked stretch. Bound now; it does nothing until the layer edits arrive.
    case hideCamera
    /// An arrow with the camera or a blur box selected in the viewer: move it 1 viewer point (10 with Shift).
    case nudge(dx: Int, dy: Int, big: Bool)
}

/// One key press, as plain values. `key` is the character without Command or Option, as the keyboard shows it
/// (a capital letter with Shift held is fine: it is lowercased here).
struct EditorKeyPress: Equatable {
    var keyCode: Int
    var key: String
    var command = false
    var shift = false
    var option = false
    var control = false
}

/// Where the keyboard is (R47).
struct EditorKeyContext: Equatable {
    var textFocused: Bool
    var sheetUp: Bool
    var editing: Bool
    /// There is a selection, a pending box or a crop for Esc to put away.
    var somethingToDismiss: Bool
    /// The viewer has the keyboard and a camera or blur box is selected in it: the arrows move that box.
    var nudging = false
}

enum EditorKeys {
    /// One frame of a 30 fps recording.
    static let frame: Double = 1.0 / 30

    private enum Code {
        static let space = 49, left = 123, right = 124, down = 125, up = 126
        static let delete = 51, forwardDelete = 117, escape = 53
    }

    /// R43 to R47. nil means "not ours": the event goes on to whoever else wants it. Keys are left alone while a
    /// text field has the keyboard, while a sheet is up, and when the editor is not showing. Control always
    /// makes another key (Control-Command-S is the sidebar's), and Option makes one too except on the arrows.
    static func action(for press: EditorKeyPress, context: EditorKeyContext) -> EditorKeyAction? {
        guard context.editing, !context.textFocused, !context.sheetUp, !press.control else { return nil }
        let key = press.key.lowercased()

        if press.command {
            guard !press.option else { return nil }
            if let undo = EditUndo.keyAction(key: key, command: true, shift: press.shift, option: false, control: false,
                                             textFocused: false, sheetUp: false, editing: true) {
                return undo == .undo ? .undo : .redo
            }
            switch key {
            case "=", "+": return .zoomIn
            case "-": return .zoomOut
            case "s": return press.shift ? nil : .save
            default: return nil
            }
        }

        if context.nudging, !press.option, [Code.left, Code.right, Code.up, Code.down].contains(press.keyCode) {
            let dx = press.keyCode == Code.left ? -1 : (press.keyCode == Code.right ? 1 : 0)
            let dy = press.keyCode == Code.up ? -1 : (press.keyCode == Code.down ? 1 : 0)
            return .nudge(dx: dx, dy: dy, big: press.shift)
        }

        switch press.keyCode {
        case Code.left, Code.right:
            let sign: Double = press.keyCode == Code.left ? -1 : 1
            if press.option { return .step(sign * frame) }
            return .step(sign * (press.shift ? 1 : 5))
        case Code.up, Code.down:
            guard !press.shift, !press.option else { return nil }
            return press.keyCode == Code.up ? .previousEdit : .nextEdit
        case Code.escape:
            return context.somethingToDismiss ? .dismiss : nil
        case Code.space:
            return press.shift || press.option ? nil : .playPause
        case Code.delete, Code.forwardDelete:
            return press.shift || press.option ? nil : .remove
        default:
            break
        }

        if key == "?" || (key == "/" && press.shift) { return .shortcuts }
        guard !press.option else { return nil }
        if press.shift {
            switch key {
            case "b": return .blur
            case "z": return .fit
            default: return nil
            }
        }
        switch key {
        case "b": return .split
        case "x": return .pickPiece
        case "h": return .hideCamera
        case "i": return .pickStart
        case "o": return .pickEnd
        case "[": return .trimStart
        case "]": return .trimEnd
        case "j": return .shuttle(.j)
        case "k": return .shuttle(.k)
        case "l": return .shuttle(.l)
        default: return nil
        }
    }
}

// MARK: - J, K, L

enum ShuttleKey: Equatable { case j, k, l }

enum ShuttleAction: Equatable {
    /// Play at this signed multiple of the normal rate (negative plays backwards).
    case play(Int)
    case pause
    /// The video cannot play in reverse: pause and go back this many seconds.
    case stepBack(Double)
}

struct ShuttleResult: Equatable {
    var action: ShuttleAction
    /// The signed multiple after the press (0 = stopped).
    var speed: Int
}

enum Shuttle {
    static let fastest = 4
    static let stepBackSeconds = 5.0

    /// R48. L plays forward and doubles on each press up to 4x; J does the same backwards, or steps back 5 seconds
    /// when the video cannot play in reverse (`AVPlayerItem.canPlayReverse`); K stops. `speed` is the signed
    /// multiple now: 0 stopped, 1 playing normally, -2 backwards at 2x.
    static func press(_ key: ShuttleKey, speed: Int, canPlayReverse: Bool) -> ShuttleResult {
        switch key {
        case .k:
            return ShuttleResult(action: .pause, speed: 0)
        case .l:
            let next = speed > 0 ? min(speed * 2, fastest) : 1
            return ShuttleResult(action: .play(next), speed: next)
        case .j:
            guard canPlayReverse else { return ShuttleResult(action: .stepBack(stepBackSeconds), speed: 0) }
            let next = speed < 0 ? max(speed * 2, -fastest) : -1
            return ShuttleResult(action: .play(next), speed: next)
        }
    }
}

// MARK: - Up and down

enum EditPoints {
    /// Two points closer than this are one (a frame and a half).
    static let same = 0.05

    /// Sorted, with points within `same` of the one before dropped.
    static func sorted(_ points: [Double]) -> [Double] {
        var result: [Double] = []
        for point in points.sorted() where result.last.map({ point - $0 >= same }) ?? true {
            result.append(point)
        }
        return result
    }

    /// R49: the first point after `time` (standing on one goes to the next).
    static func next(after time: Double, in points: [Double]) -> Double? {
        points.first { $0 > time + same }
    }

    static func previous(before time: Double, in points: [Double]) -> Double? {
        points.last { $0 < time - same }
    }
}

// MARK: - Split and X

enum SplitRules {
    /// A split closer than this to an edge or to another split is not made.
    static let gap = 0.2

    /// R50: the splits with `time` added, or nil when it cannot go there: outside every kept stretch, within `gap` of
    /// its ends (a join is such an end), or within `gap` of a split already there. `keptSpans` are the stretches that
    /// are not trimmed away: the original's, then each joined clip's, in timeline time.
    static func add(at time: Double, to splits: [Double], keptSpans: [ClosedRange<Double>]) -> [Double]? {
        guard keptSpans.contains(where: { time > $0.lowerBound + gap && time < $0.upperBound - gap }),
              !splits.contains(where: { abs($0 - time) < gap }) else { return nil }
        return (splits + [time]).sorted()
    }

    /// R50: the piece of the video under `time`: from the split or edge before it to the one after it. nil when
    /// `time` is trimmed away.
    static func piece(at time: Double, splits: [Double], keptSpans: [ClosedRange<Double>]) -> ClosedRange<Double>? {
        guard let span = keptSpans.first(where: { $0.contains(time) }) else { return nil }
        let inside = splits.filter { $0 > span.lowerBound && $0 < span.upperBound }
        let lower = inside.filter { $0 <= time }.max() ?? span.lowerBound
        let upper = inside.filter { $0 > time }.min() ?? span.upperBound
        return upper - lower > 0.01 ? lower...upper : nil
    }
}

// MARK: - The shortcut sheet

struct EditorShortcutRow: Equatable {
    var group: String
    var keys: [String]
    var does: String
}

enum EditorShortcuts {
    static let groups = ["Playing", "Picking", "Editing", "The timeline", "The page"]

    /// R46: every key, grouped. Each key is in exactly one row. No em dashes.
    static let rows: [EditorShortcutRow] = [
        EditorShortcutRow(group: "Playing", keys: ["Space"], does: "Play or pause"),
        EditorShortcutRow(group: "Playing", keys: ["J", "K", "L"],
                    does: "Back, pause, forward. Press J or L again for 2\u{00D7}, then 4\u{00D7}"),
        EditorShortcutRow(group: "Playing", keys: ["\u{2190}", "\u{2192}"],
                    does: "Back or forward 5 seconds. Shift for 1 second, Option for one frame. With the camera or a blur box selected in the picture, they move it instead: 1 point, Shift for 10"),
        EditorShortcutRow(group: "Playing", keys: ["\u{2191}", "\u{2193}"],
                    does: "Go to the previous or next edit, split, join or marked clip (or move a selected box up or down)"),
        EditorShortcutRow(group: "Picking", keys: ["I", "O"], does: "Start or end the picked stretch at the playhead"),
        EditorShortcutRow(group: "Picking", keys: ["X"], does: "Pick the piece under the playhead"),
        EditorShortcutRow(group: "Picking", keys: ["Esc"], does: "Let go of what is picked or selected"),
        EditorShortcutRow(group: "Editing", keys: ["B"], does: "Split at the playhead"),
        EditorShortcutRow(group: "Editing", keys: ["\u{21E7}B"], does: "Blur part of the picture"),
        EditorShortcutRow(group: "Editing", keys: ["H"],
                    does: "Hide the camera for the picked stretch"),
        EditorShortcutRow(group: "Editing", keys: ["\u{232B}"], does: "Remove the picked stretch, or the selected edit"),
        EditorShortcutRow(group: "Editing", keys: ["["], does: "Trim the start to the playhead"),
        EditorShortcutRow(group: "Editing", keys: ["]"], does: "Trim the end to the playhead"),
        EditorShortcutRow(group: "Editing", keys: ["\u{2318}Z"], does: "Undo"),
        EditorShortcutRow(group: "Editing", keys: ["\u{21E7}\u{2318}Z"], does: "Redo"),
        EditorShortcutRow(group: "The timeline", keys: ["\u{2318}="], does: "Zoom in"),
        EditorShortcutRow(group: "The timeline", keys: ["\u{2318}-"], does: "Zoom out"),
        EditorShortcutRow(group: "The timeline", keys: ["\u{21E7}Z"], does: "Fit the whole video"),
        EditorShortcutRow(group: "The page", keys: ["\u{2318}S"], does: "Save as a new recording"),
        EditorShortcutRow(group: "The page", keys: ["?"], does: "Show this list"),
    ]

    static func rows(in group: String) -> [EditorShortcutRow] { rows.filter { $0.group == group } }
}
