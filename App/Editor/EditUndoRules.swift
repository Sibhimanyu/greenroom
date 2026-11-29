//
//  EditUndoRules.swift
//
//  The editor's undo as pure rules (Foundation only, Tests/EditUndoRulesTests.swift,
//  docs/specs/editor-redesign.md R1 and R2): the two stacks, one step per drag,
//  the music settings as one value, and which key press means Undo or Redo.
//
import Foundation

/// Undo and redo stacks of whole-editor snapshots.
struct UndoHistory<State> {
    private(set) var undoStack: [State] = []
    private(set) var redoStack: [State] = []
    /// When the last coalesced change arrived (a drag keeps this moving).
    private var lastChange: Date?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// A new edit is about to happen: remember how things are now.
    mutating func push(_ before: State) {
        undoStack.append(before)
        redoStack = []
    }

    /// A change that may come as a stream (a slider, a drag): only the first of
    /// a run, after `gap` seconds of quiet, pushes a step (R2).
    @discardableResult
    mutating func pushCoalesced(_ before: State, at now: Date, gap: TimeInterval = EditUndo.dragGap) -> Bool {
        defer { lastChange = now }
        if let last = lastChange, now.timeIntervalSince(last) < gap { return false }
        push(before)
        return true
    }

    /// The state to go back to, given how things are now; nil with nothing to undo.
    mutating func undo(current: State) -> State? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        lastChange = nil
        return previous
    }

    mutating func redo(current: State) -> State? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        lastChange = nil
        return next
    }

    mutating func clear() {
        undoStack = []
        redoStack = []
        lastChange = nil
    }
}

enum EditUndo {
    /// A change within this many seconds of the one before belongs to the same drag.
    static let dragGap: TimeInterval = 0.8

    enum KeyAction: Equatable { case undo, redo }

    /// R1: Command-Z undoes, Shift-Command-Z redoes. Left alone when a text
    /// field has the keyboard, a sheet is up, or the editor is not showing;
    /// Option and Control make it some other key.
    static func keyAction(key: String, command: Bool, shift: Bool, option: Bool, control: Bool,
                          textFocused: Bool, sheetUp: Bool, editing: Bool) -> KeyAction? {
        guard editing, command, !option, !control, !textFocused, !sheetUp,
              key.lowercased() == "z" else { return nil }
        return shift ? .redo : .undo
    }
}

/// The background music's settings as one value (R2): everything the editor
/// lets a person change about it.
struct EditorMusic: Equatable {
    var url: URL?
    var volume: Double = 0.8
    var start: Double = 0
    var duration: Double = 0
    var clipStart: Double = 0
    var clipEnd: Double = 0
    var loops = false
    var fades = true
}
