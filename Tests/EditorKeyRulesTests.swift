import XCTest

/// The editor's keys as pure rules (docs/specs/editor-redesign.md R43 to R50).
final class EditorKeyRulesTests: XCTestCase {
    private let free = EditorKeyContext(textFocused: false, sheetUp: false, editing: true, somethingToDismiss: false)

    private func press(_ key: String = "", code: Int = -1, cmd: Bool = false, shift: Bool = false,
                       opt: Bool = false, ctrl: Bool = false, _ context: EditorKeyContext? = nil) -> EditorKeyAction? {
        EditorKeys.action(for: EditorKeyPress(keyCode: code, key: key, command: cmd, shift: shift, option: opt, control: ctrl),
                          context: context ?? free)
    }

    // Spec: editor-redesign R43
    func testTheLetterKeys() {
        XCTAssertEqual(press("b"), .split)
        XCTAssertEqual(press("b", shift: true), .blur)
        XCTAssertEqual(press("B", shift: true), .blur)
        XCTAssertEqual(press("x"), .pickPiece)
        XCTAssertEqual(press("h"), .hideCamera)
        XCTAssertEqual(press("i"), .pickStart)
        XCTAssertEqual(press("o"), .pickEnd)
        XCTAssertEqual(press("["), .trimStart)
        XCTAssertEqual(press("]"), .trimEnd)
        XCTAssertEqual(press("j"), .shuttle(.j))
        XCTAssertEqual(press("k"), .shuttle(.k))
        XCTAssertEqual(press("l"), .shuttle(.l))
        XCTAssertEqual(press("z", shift: true), .fit)
        XCTAssertNil(press("z"), "plain Z is not Fit")
    }

    // Spec: editor-redesign R43
    func testSpaceArrowsAndDeleteUseKeyCodes() {
        XCTAssertEqual(press(code: 49), .playPause)
        XCTAssertEqual(press(code: 123), .step(-5))
        XCTAssertEqual(press(code: 124), .step(5))
        XCTAssertEqual(press(code: 123, shift: true), .step(-1))
        XCTAssertEqual(press(code: 124, shift: true), .step(1))
        XCTAssertEqual(press(code: 123, opt: true), .step(-EditorKeys.frame))
        XCTAssertEqual(press(code: 124, opt: true), .step(EditorKeys.frame))
        XCTAssertEqual(press(code: 126), .previousEdit)
        XCTAssertEqual(press(code: 125), .nextEdit)
        XCTAssertEqual(press(code: 51), .remove)
        XCTAssertEqual(press(code: 117), .remove)
    }

    // Spec: editor-redesign R44
    func testCommandKeys() {
        XCTAssertEqual(press("z", cmd: true), .undo)
        XCTAssertEqual(press("z", cmd: true, shift: true), .redo)
        XCTAssertEqual(press("s", cmd: true), .save)
        XCTAssertEqual(press("=", cmd: true), .zoomIn)
        XCTAssertEqual(press("+", cmd: true), .zoomIn)
        XCTAssertEqual(press("-", cmd: true), .zoomOut)
        XCTAssertNil(press("s", cmd: true, shift: true), "Shift-Command-S is Save As, not ours")
        XCTAssertNil(press("s", cmd: true, ctrl: true), "Control-Command-S is the sidebar key")
        XCTAssertNil(press("[", cmd: true), "Command-[ is Back, left to the page")
        XCTAssertNil(press("b", cmd: true), "Command-B is the sidebar's")
    }

    // Spec: editor-redesign R45
    func testEscapeLetsGoOfThingsAndNeverLeavesThePage() {
        XCTAssertNil(press(code: 53), "nothing to let go of: the key is left alone, the page stays")
        let busy = EditorKeyContext(textFocused: false, sheetUp: false, editing: true, somethingToDismiss: true)
        XCTAssertEqual(press(code: 53, busy), .dismiss)
    }

    // Spec: editor-redesign R46
    func testQuestionMarkOpensTheShortcutSheet() {
        XCTAssertEqual(press("?", shift: true), .shortcuts)
        XCTAssertEqual(press("/", shift: true), .shortcuts, "Shift-/ on a US keyboard")
        XCTAssertNil(press("/"))
    }

    // Spec: editor-redesign R47
    func testKeysAreIgnoredWhileTypingOrInASheetOrOutsideEditing() {
        let typing = EditorKeyContext(textFocused: true, sheetUp: false, editing: true, somethingToDismiss: true)
        let sheet = EditorKeyContext(textFocused: false, sheetUp: true, editing: true, somethingToDismiss: true)
        let away = EditorKeyContext(textFocused: false, sheetUp: false, editing: false, somethingToDismiss: true)
        for context in [typing, sheet, away] {
            XCTAssertNil(press("b", context))
            XCTAssertNil(press("s", cmd: true, context))
            XCTAssertNil(press("z", cmd: true, context))
            XCTAssertNil(press(code: 49, context))
            XCTAssertNil(press(code: 53, context))
            XCTAssertNil(press("?", shift: true, context))
        }
    }

    // Spec: editor-redesign R47
    func testControlAndOptionMakeOtherKeys() {
        XCTAssertNil(press("b", ctrl: true))
        XCTAssertNil(press("b", opt: true), "Option-B types a character")
        XCTAssertNil(press("x", shift: true))
        XCTAssertNil(press("j", shift: true))
        XCTAssertNil(press(code: 126, shift: true))
        XCTAssertNil(press(code: 49, cmd: true))
    }

    // Spec: editor-redesign R44
    func testNoKeyIsBoundTwice() {
        var seen: [String: String] = [:]
        for row in EditorShortcuts.rows {
            for key in row.keys {
                XCTAssertNil(seen[key], "\(key) is both '\(seen[key] ?? "")' and '\(row.does)'")
                seen[key] = row.does
            }
        }
    }

    // Spec: editor-redesign R46
    func testTheSheetNamesEveryKey() {
        let keys = Set(EditorShortcuts.rows.flatMap(\.keys))
        for needed in ["Space", "J", "K", "L", "\u{2190}", "\u{2192}", "\u{2191}", "\u{2193}", "I", "O", "X", "B",
                       "\u{21E7}B", "H", "\u{232B}", "[", "]", "\u{2318}Z", "\u{21E7}\u{2318}Z", "\u{2318}=", "\u{2318}-",
                       "\u{21E7}Z", "\u{2318}S", "Esc", "?"] {
            XCTAssertTrue(keys.contains(needed), "the shortcut sheet does not name \(needed)")
        }
        XCTAssertFalse(EditorShortcuts.rows.contains { $0.does.contains("\u{2014}") }, "no em dashes")
        XCTAssertFalse(EditorShortcuts.rows.first { $0.keys.contains("H") }!.does.contains("later update"),
                       "H works since the layer edits (P4)")
        XCTAssertTrue(EditorShortcuts.rows.first { $0.keys.contains("\u{2190}") }!.does.contains("selected"),
                      "the arrows' row says they move a selected box")
    }

    // Spec: editor-redesign R74
    func testArrowsNudgeASelectedBoxInTheViewer() {
        let box = EditorKeyContext(textFocused: false, sheetUp: false, editing: true, somethingToDismiss: true, nudging: true)
        func press(_ code: Int, shift: Bool = false, option: Bool = false) -> EditorKeyPress {
            EditorKeyPress(keyCode: code, key: "", shift: shift, option: option)
        }
        XCTAssertEqual(EditorKeys.action(for: press(123), context: box), .nudge(dx: -1, dy: 0, big: false))
        XCTAssertEqual(EditorKeys.action(for: press(124, shift: true), context: box), .nudge(dx: 1, dy: 0, big: true))
        XCTAssertEqual(EditorKeys.action(for: press(126), context: box), .nudge(dx: 0, dy: -1, big: false))
        XCTAssertEqual(EditorKeys.action(for: press(125, shift: true), context: box), .nudge(dx: 0, dy: 1, big: true))
        XCTAssertEqual(EditorKeys.action(for: press(123, option: true), context: box), .step(-EditorKeys.frame),
                       "Option keeps its frame step")
        XCTAssertEqual(EditorKeys.action(for: press(53), context: box), .dismiss, "Esc lets go of the box")
        XCTAssertEqual(EditorKeys.action(for: press(123), context: free), .step(-5), "no box selected: the playhead moves")
        let typing = EditorKeyContext(textFocused: true, sheetUp: false, editing: true, somethingToDismiss: true, nudging: true)
        XCTAssertNil(EditorKeys.action(for: press(123), context: typing), "never while typing")
    }

    // Spec: editor-redesign R48
    func testShuttleStepsUpTo4xAndBack() {
        XCTAssertEqual(Shuttle.press(.l, speed: 0, canPlayReverse: true), ShuttleResult(action: .play(1), speed: 1))
        XCTAssertEqual(Shuttle.press(.l, speed: 1, canPlayReverse: true), ShuttleResult(action: .play(2), speed: 2))
        XCTAssertEqual(Shuttle.press(.l, speed: 2, canPlayReverse: true), ShuttleResult(action: .play(4), speed: 4))
        XCTAssertEqual(Shuttle.press(.l, speed: 4, canPlayReverse: true), ShuttleResult(action: .play(4), speed: 4))
        XCTAssertEqual(Shuttle.press(.l, speed: -2, canPlayReverse: true), ShuttleResult(action: .play(1), speed: 1))
        XCTAssertEqual(Shuttle.press(.j, speed: 0, canPlayReverse: true), ShuttleResult(action: .play(-1), speed: -1))
        XCTAssertEqual(Shuttle.press(.j, speed: -1, canPlayReverse: true), ShuttleResult(action: .play(-2), speed: -2))
        XCTAssertEqual(Shuttle.press(.j, speed: -4, canPlayReverse: true), ShuttleResult(action: .play(-4), speed: -4))
        XCTAssertEqual(Shuttle.press(.j, speed: 2, canPlayReverse: true), ShuttleResult(action: .play(-1), speed: -1))
        XCTAssertEqual(Shuttle.press(.k, speed: 4, canPlayReverse: true), ShuttleResult(action: .pause, speed: 0))
        XCTAssertEqual(Shuttle.press(.k, speed: -2, canPlayReverse: true), ShuttleResult(action: .pause, speed: 0))
    }

    // Spec: editor-redesign R48
    func testShuttleBackFallsBackToAStepWhenTheVideoCannotPlayInReverse() {
        let result = Shuttle.press(.j, speed: 1, canPlayReverse: false)
        XCTAssertEqual(result, ShuttleResult(action: .stepBack(5), speed: 0))
        XCTAssertEqual(Shuttle.press(.j, speed: 0, canPlayReverse: false).action, .stepBack(5))
        // Forward is never affected.
        XCTAssertEqual(Shuttle.press(.l, speed: 0, canPlayReverse: false).action, .play(1))
    }

    // Spec: editor-redesign R49
    func testPreviousAndNextEdit() {
        let points = EditPoints.sorted([30, 10, 20.01, 20, 55])
        XCTAssertEqual(points, [10, 20, 30, 55], "sorted, and two within a few frames count once")
        XCTAssertEqual(EditPoints.next(after: 0, in: points), 10)
        XCTAssertEqual(EditPoints.next(after: 10, in: points), 20, "standing on one goes to the following")
        XCTAssertEqual(EditPoints.next(after: 10.02, in: points), 20)
        XCTAssertNil(EditPoints.next(after: 55, in: points))
        XCTAssertEqual(EditPoints.previous(before: 100, in: points), 55)
        XCTAssertEqual(EditPoints.previous(before: 30, in: points), 20)
        XCTAssertEqual(EditPoints.previous(before: 30.02, in: points), 20)
        XCTAssertNil(EditPoints.previous(before: 10, in: points))
        XCTAssertNil(EditPoints.next(after: 0, in: []))
    }

    // Spec: editor-redesign R50
    func testSplitsLandInsideKeptStretchesAndNotNearEachOther() {
        let spans: [ClosedRange<Double>] = [38...600, 600...700]
        XCTAssertEqual(SplitRules.add(at: 300, to: [], keptSpans: spans), [300])
        XCTAssertEqual(SplitRules.add(at: 100, to: [300], keptSpans: spans), [100, 300])
        XCTAssertNil(SplitRules.add(at: 300.1, to: [300], keptSpans: spans), "already split there")
        XCTAssertNil(SplitRules.add(at: 10, to: [], keptSpans: spans), "trimmed away")
        XCTAssertNil(SplitRules.add(at: 38.05, to: [], keptSpans: spans), "at the very edge")
        XCTAssertNil(SplitRules.add(at: 600, to: [], keptSpans: spans), "a join is already an edge")
        XCTAssertNil(SplitRules.add(at: 800, to: [], keptSpans: spans), "past the end")
    }

    // Spec: editor-redesign R50
    func testPickPieceIsTheStretchBetweenSplitsAndEdges() {
        let spans: [ClosedRange<Double>] = [38...600, 600...700]
        XCTAssertEqual(SplitRules.piece(at: 100, splits: [], keptSpans: spans), 38...600)
        XCTAssertEqual(SplitRules.piece(at: 100, splits: [200, 400], keptSpans: spans), 38...200)
        XCTAssertEqual(SplitRules.piece(at: 300, splits: [200, 400], keptSpans: spans), 200...400)
        XCTAssertEqual(SplitRules.piece(at: 500, splits: [200, 400], keptSpans: spans), 400...600)
        XCTAssertEqual(SplitRules.piece(at: 650, splits: [200, 400], keptSpans: spans), 600...700)
        XCTAssertNil(SplitRules.piece(at: 10, splits: [200], keptSpans: spans), "trimmed away")
        XCTAssertNil(SplitRules.piece(at: 900, splits: [], keptSpans: spans))
    }
}
