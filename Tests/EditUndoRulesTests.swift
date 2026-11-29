import XCTest

/// The editor's undo (docs/specs/editor-redesign.md R1, R2).
final class EditUndoRulesTests: XCTestCase {
    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + seconds) }

    // Spec: editor-redesign R2
    func testUndoThenRedoWalksTheStates() {
        var history = UndoHistory<Int>()
        history.push(1)          // edit made while the state was 1; it is 2 now
        history.push(2)          // then 3
        XCTAssertEqual(history.undo(current: 3), 2)
        XCTAssertEqual(history.undo(current: 2), 1)
        XCTAssertNil(history.undo(current: 1))
        XCTAssertEqual(history.redo(current: 1), 2)
        XCTAssertEqual(history.redo(current: 2), 3)
        XCTAssertNil(history.redo(current: 3))
    }

    // Spec: editor-redesign R2
    func testANewEditClearsRedo() {
        var history = UndoHistory<Int>()
        history.push(1)
        _ = history.undo(current: 2)
        XCTAssertTrue(history.canRedo)
        history.push(1)
        XCTAssertFalse(history.canRedo)
    }

    // Spec: editor-redesign R2
    func testADragIsOneStep() {
        var history = UndoHistory<Double>()
        XCTAssertTrue(history.pushCoalesced(0.8, at: at(0)))
        for tick in 1...30 {
            XCTAssertFalse(history.pushCoalesced(0.8 + Double(tick), at: at(Double(tick) * 0.02)))
        }
        XCTAssertEqual(history.undoStack, [0.8], "the step is the value at the drag's start")
        XCTAssertTrue(history.pushCoalesced(31, at: at(5)), "a later change is a new step")
        XCTAssertEqual(history.undoStack.count, 2)
    }

    // Spec: editor-redesign R2
    func testAfterAnUndoTheNextChangeIsANewStep() {
        var history = UndoHistory<Int>()
        history.pushCoalesced(1, at: at(0))
        _ = history.undo(current: 2)
        XCTAssertTrue(history.pushCoalesced(1, at: at(0.1)))
    }

    // Spec: editor-redesign R2
    func testClearForgetsEverything() {
        var history = UndoHistory<Int>()
        history.push(1)
        _ = history.undo(current: 2)
        history.clear()
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
    }

    private func key(_ k: String, command: Bool = true, shift: Bool = false, option: Bool = false, control: Bool = false,
                     text: Bool = false, sheet: Bool = false, editing: Bool = true) -> EditUndo.KeyAction? {
        EditUndo.keyAction(key: k, command: command, shift: shift, option: option, control: control,
                           textFocused: text, sheetUp: sheet, editing: editing)
    }

    // Spec: editor-redesign R1
    func testCommandZUndoesAndShiftCommandZRedoes() {
        XCTAssertEqual(key("z"), .undo)
        XCTAssertEqual(key("z", shift: true), .redo)
        XCTAssertEqual(key("Z", shift: true), .redo)
    }

    // Spec: editor-redesign R1
    func testTheKeyIsLeftAloneWhereItIsNotOurs() {
        XCTAssertNil(key("z", text: true), "a text field keeps it")
        XCTAssertNil(key("z", sheet: true))
        XCTAssertNil(key("z", editing: false))
        XCTAssertNil(key("z", command: false))
        XCTAssertNil(key("z", option: true))
        XCTAssertNil(key("z", control: true))
        XCTAssertNil(key("x"))
    }

    // Spec: editor-redesign R2
    func testMusicIsOneValueSoOneStepRestoresAllOfIt() {
        let a = EditorMusic(url: URL(fileURLWithPath: "/m.mp3"), volume: 0.5, start: 3, duration: 90, clipStart: 1, clipEnd: 30, loops: true, fades: false)
        var b = a
        b.volume = 0.9
        XCTAssertNotEqual(a, b)
        var history = UndoHistory<EditorMusic>()
        history.push(a)
        XCTAssertEqual(history.undo(current: b), a)
    }
}
