import XCTest

final class LabShortcutRulesTests: XCTestCase {
    func testTheTableMatchesThePlan() {
        let want: [LabCommand: String] = [
            .newSession: "\u{2318}N", .record: "\u{2318}R", .pause: "\u{2318}P", .stop: "\u{2318}.", .nextTask: "\u{2318}\u{2192}",
            .focus1: "\u{2318}1", .focus4: "\u{2318}4", .backToGrid: "\u{2318}0", .talkFocused: "Space", .talkAll: "\u{2325}Space",
            .listen: "M", .draw: "D", .note: "\u{2318}L", .control: "\u{21E7}\u{2318}C",
        ]
        for (command, display) in want { XCTAssertEqual(command.chord?.display, display, command.rawValue) }
        XCTAssertEqual(LabCommand.backAlso.display, "Esc")
    }

    func testNoTwoCommandsShareAKey() {
        let chords = LabCommand.allCases.compactMap(\.chord)
        XCTAssertEqual(Set(chords).count, chords.count)
    }

    func testOnlyCommandKeysAreMenuKeysSoTypingIsSafe() {
        for c in LabCommand.allCases where c.chord != nil {
            XCTAssertEqual(c.isMenuKey, c.chord!.modifiers.contains(.command), c.rawValue)
        }
        XCTAssertFalse(LabCommand.listen.isMenuKey)
        XCTAssertFalse(LabCommand.draw.isMenuKey)
        XCTAssertFalse(LabCommand.talkAll.isMenuKey)
        XCTAssertTrue(LabCommand.talkAll.isHold && LabCommand.talkFocused.isHold)
    }

    func testEveryCommandIsInTheMenu() {
        let inMenu = Set(LabShortcutRules.menuGroups.flatMap { $0 })
        XCTAssertEqual(inMenu, Set(LabCommand.allCases))
    }

    private func room(_ f: (inout LabCommandContext) -> Void = { _ in }) -> LabCommandContext {
        var c = LabCommandContext()
        c.readyDevices = 2; c.totalDevices = 2; c.testerLabels = ["Tester 1", "Tester 2"]
        f(&c)
        return c
    }

    func testRecordPauseStopFollowTheTake() {
        let idle = room()
        XCTAssertNil(LabShortcutRules.reason(.record, idle))
        XCTAssertNotNil(LabShortcutRules.reason(.pause, idle))
        XCTAssertNotNil(LabShortcutRules.reason(.stop, idle))
        let rec = room { $0.state = .recording }
        XCTAssertNotNil(LabShortcutRules.reason(.record, rec))
        XCTAssertNil(LabShortcutRules.reason(.pause, rec))
        XCTAssertNil(LabShortcutRules.reason(.stop, rec))
        XCTAssertEqual(LabShortcutRules.title(.pause, room { $0.state = .paused }), "Resume")
        XCTAssertEqual(LabShortcutRules.title(.pause, rec), "Pause")
        XCTAssertNotNil(LabShortcutRules.reason(.newSession, rec), "a take in progress keeps the room")
        XCTAssertNil(LabShortcutRules.reason(.newSession, idle))
    }

    func testRecordReasonIsTheConsoleRulesOwn() {
        let none = room { $0.readyDevices = 0 }
        XCTAssertEqual(LabShortcutRules.reason(.record, none),
                       LabConsoleRules.recordBlockReason(state: .idle, readyDevices: 0, totalDevices: 2))
    }

    func testFocusKeysNeedTheTester() {
        let one = room { $0.testerLabels = ["Tester 1"]; $0.totalDevices = 1 }
        XCTAssertNil(LabShortcutRules.reason(.focus1, one))
        XCTAssertNotNil(LabShortcutRules.reason(.focus2, one))
        XCTAssertNotNil(LabShortcutRules.reason(.backToGrid, one))
        XCTAssertNil(LabShortcutRules.reason(.backToGrid, room { $0.focusedIndex = 0 }))
        XCTAssertEqual(LabShortcutRules.title(.focus2, room()), "Focus Tester 2")
    }

    func testPerTesterCommandsNeedAFocusedConnectedTile() {
        XCTAssertEqual(LabShortcutRules.reason(.listen, room()), LabShortcutRules.focusFirst)
        XCTAssertEqual(LabShortcutRules.reason(.draw, room()), LabShortcutRules.focusFirst)
        let focused = room { $0.focusedIndex = 1; $0.focusedConnected = true; $0.focusedHasScreen = true }
        for c in [LabCommand.listen, .draw, .control, .talkFocused] { XCTAssertNil(LabShortcutRules.reason(c, focused), c.rawValue) }
        let down = room { $0.focusedIndex = 1; $0.focusedConnected = false }
        XCTAssertTrue(LabShortcutRules.reason(.talkFocused, down)!.contains("not connected"))
        XCTAssertTrue(LabShortcutRules.reason(.control, down)!.contains("not connected"))
        XCTAssertTrue(LabShortcutRules.reason(.draw, down)!.contains("picture"))
        XCTAssertEqual(LabShortcutRules.title(.control, room { $0.focusedIndex = 0; $0.focusedInControl = true }), "Give Control Back")
        XCTAssertEqual(LabShortcutRules.title(.talkFocused, focused), "Talk to Tester 2 (hold)")
    }

    func testNoteAndTalkAll() {
        XCTAssertEqual(LabShortcutRules.reason(.note, room()), LabNoteRules.startRecordingReason)
        XCTAssertNil(LabShortcutRules.reason(.note, room { $0.state = .recording }))
        XCTAssertNotNil(LabShortcutRules.reason(.talkAll, room { $0.readyDevices = 0 }))
        XCTAssertNil(LabShortcutRules.reason(.talkAll, room()))
    }

    func testNothingRunsWithoutARoom() {
        let none = room { $0.roomOpen = false }
        XCTAssertEqual(LabShortcutRules.reason(.record, none), LabShortcutRules.noRoom)
        XCTAssertNil(LabShortcutRules.reason(.newSession, none))
    }

    func testNextTaskTakesTheStripsReason() {
        let tasks = [LabTask(id: "t1", title: "A"), LabTask(id: "t2", title: "B")]
        let strip = LabTaskStripRules.strip(tasks: tasks, progress: LabTaskProgress(), takeRunning: false)
        XCTAssertEqual(LabShortcutRules.reason(.nextTask, room { $0.strip = strip }), strip.actionReason)
        XCTAssertEqual(LabShortcutRules.title(.nextTask, room { $0.strip = strip }), "Start Task 1")
    }
}
