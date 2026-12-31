import XCTest

/// A press that ends, removes or deletes something one more press cannot bring back asks first, and does nothing
/// until it is answered with a yes.
@MainActor final class RoomAskFirstTests: XCTestCase {
    private var world: RoomWorld!

    override func setUp() async throws {
        world = try RoomWorld()
        let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
        XCTAssertTrue(world.visit.open(id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
        world.engine.roomFacts.isLive = true
        world.engine.roomFacts.isSettled = true
        world.beat.run()
    }

    override func tearDown() async throws { world.remove() }

    /// A call, whose link the room keeps.
    private func call() {
        world.engine.oneLinkIsInUse = true
        world.engine.roomFacts.isCall = true
        world.beat.run()
    }

    // MARK: Ways out of the room

    func testARoomWithOnlyYouClosesAtOnceEveryWay() throws {
        world.actions.showRooms()
        XCTAssertNil(world.visit.openID, "back")
        XCTAssertEqual(world.windowAsked, 0)
        XCTAssertFalse(RoomSessionRules.quitIsAsked(live: true, roomIsOpen: true, rolling: false, remoteHere: false))
        XCTAssertEqual(RoomSessionRules.closingWindow(roomIsOpen: true, recording: false, countdown: false,
                                                      takeStarting: false), .closeRoom)
    }

    func testBackAskesAboutACallWithNobodyElseInIt() {
        call()
        world.actions.showRooms()
        XCTAssertNotNil(world.visit.openID)
        XCTAssertTrue(world.visit.state.closeAsked)
        XCTAssertFalse(world.engine.asked.contains("close"), "nothing is lost without a yes")
        XCTAssertEqual(world.current?.sheet, .close)
        XCTAssertEqual(world.current?.closeSheet.title, "End the room?")
        XCTAssertEqual(world.current?.closeSheet.button, "End")
        XCTAssertEqual(world.current?.closeSheet.text,
                       "Nobody else is here. This room\u{2019}s link stops working until you open it again.")
        world.actions.cancelSheet()
        world.beat.run()
        XCTAssertNil(world.current?.sheet)
        XCTAssertNotNil(world.visit.openID)
        world.actions.showRooms()
        world.actions.confirmClose()
        XCTAssertNil(world.visit.openID)
        XCTAssertEqual(world.windowAsked, 0, "one question for one act")
    }

    func testCloseRoomAsksTheSameAsBack() {
        call()
        world.actions.askToClose()
        XCTAssertNotNil(world.visit.openID)
        XCTAssertTrue(world.visit.state.closeAsked)
    }

    func testARoomWhoseLinkLetsPeopleInIsAskedAboutToo() {
        world.engine.linkLetsIn = true
        world.actions.showRooms()
        XCTAssertNotNil(world.visit.openID)
        XCTAssertTrue(world.visit.state.closeAsked)
    }

    func testAMeetingBeingMadeIsAskedAbout() {
        world.visit.state.guests = .joining(thenRecord: false)
        world.actions.askToClose()
        XCTAssertNotNil(world.visit.openID)
    }

    func testTheWindowAsksOnceAboutAnEmptyCall() {
        call()
        world.choice = .stay
        XCTAssertFalse(world.closer.mayCloseWindow())
        XCTAssertNotNil(world.visit.openID)
        XCTAssertEqual(world.windowAsked, 1)
        world.choice = .end
        XCTAssertTrue(world.closer.mayCloseWindow())
        world.closer.windowClosed()
        XCTAssertNil(world.visit.openID)
        XCTAssertEqual(world.windowAsked, 2)
        XCTAssertTrue(world.turns.isEmpty)
    }

    func testTheWindowsQuestionIsInTheSameWords() {
        let empty = RoomSessionRules.closeQuestion(recording: false, here: RoomPeopleHere(), meeting: true)
        XCTAssertEqual(empty.choices, [.end, .leave, .stay])
        XCTAssertTrue(empty.text.hasPrefix(
            "Nobody else is here. This room\u{2019}s link stops working until you open it again. Or keep it running"))
        // Escape stays, and Return never ends.
        let prompt = RoomAskFirst.closeWindow(title: "", text: empty.text, choices: empty.choices)
        XCTAssertEqual(prompt.escape, 2)
        XCTAssertEqual(prompt.returns(), 2)
    }

    func testClosingWhileRecordingAsksOnceForBoth() {
        call()
        world.engine.recordTake()
        world.beat.run()
        world.actions.showRooms()
        XCTAssertEqual(world.current?.closeSheet.text,
                       "The recording is saved first. Nobody else is here. This room\u{2019}s link stops working until you open it again.")
        world.actions.confirmClose()
        XCTAssertEqual(world.engine.asked.filter { $0 == "ask to stop" }, [])
        XCTAssertTrue(world.visit.openID == nil)
    }

    func testWhoIsHereIsNamedAndTheTitleSaysTheMeetingEnds() {
        let words = RoomSessionRules.closeWords(meeting: false, linkKept: true, recording: false, here: ["Maya"])
        XCTAssertEqual(words.title, "End the room?")
        XCTAssertEqual(words.text, "Maya will be disconnected. The room keeps its setup for next time.")
        let take = RoomSessionRules.closeWords(meeting: false, linkKept: true, recording: true, here: [])
        XCTAssertEqual(take.title, "End the room?")
        XCTAssertEqual(take.button, "End")
        XCTAssertEqual(RoomSessionRules.nobodyElse(linkKept: false, linkSent: false), "Nobody else is here. This room\u{2019}s link stops working.")
        XCTAssertEqual(RoomSessionRules.nobodyElse(linkKept: false, linkSent: true), "Nobody else is here. The link you sent stops working.")
    }

    func testQuitSaysTheMeetingEnds() {
        let asked = RoomSessionRules.quitQuestion(recording: false, disconnects: [], uploading: false, meeting: true)
        XCTAssertEqual(asked.title, "End the meeting and quit?")
        XCTAssertEqual(asked.text, "Nobody else is here. This room\u{2019}s link stops working until you open it again.")
        XCTAssertEqual(asked.buttons, ["End meeting and quit", "Cancel"])
        XCTAssertEqual(asked.returns(), 1)
    }

    // MARK: Stop

    func testStopAsksWithTheTimeAndAGoodAnswerStopsIt() {
        world.engine.recordTake()
        world.beat.run()
        world.actions.stop()
        XCTAssertTrue(world.engine.roomFacts.isRecording)
        guard case .stopRecording(let title, let text)? = world.current?.sheet else { return XCTFail("no question") }
        XCTAssertEqual(title, "Stop recording?")
        XCTAssertTrue(text.hasSuffix("so far. It is saved, and Record starts a new one."))
        // Pressed again, a double click: not the answer.
        let asked = world.engine.asked
        world.actions.stop()
        XCTAssertEqual(world.engine.asked, asked)
        world.actions.cancelSheet()
        world.beat.run()
        XCTAssertNil(world.current?.sheet)
        XCTAssertTrue(world.engine.roomFacts.isRecording)
        world.actions.stop()
        world.actions.confirmStop()
        XCTAssertFalse(world.engine.roomFacts.isRecording)
    }

    func testTheQuestionGoesWithItsTake() {
        world.engine.recordTake()
        world.beat.run()
        world.actions.stop()
        world.engine.stopped()
        world.beat.run()
        XCTAssertNil(world.current?.sheet)
        XCTAssertEqual(RoomSheet.stopWords(seconds: 724), "12:04 so far. It is saved, and Record starts a new one.")
        XCTAssertTrue(RoomSheet.stopRecording(title: "", text: "").asksOnTheBar)
        XCTAssertTrue(RoomSheet.close.asksOnTheBar)
        XCTAssertFalse(RoomSheet.closeInRoom.asksOnTheBar)
    }

    // MARK: Everything else

    /// Each press with something to lose: nothing until the yes, nothing after Cancel.
    func testNothingIsLostWithoutAYes() {
        let engine = FakeRoom()
        let panels = RoomPanels(engine: engine, visit: world.visit, entrance: world.entrance)
        var done: [String] = []
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        var row = RoomInvitedRow(id: "7", who: "maya@zoho.com", role: .moderator, status: "")
        row.menu = [.sendAgain, .withdraw]
        model.invited = [row]
        panels.shown = { model }
        panels.signOut = { done.append("sign out") }
        var a = RoomActions()
        a.hideQuestion = { done.append("hide \($0)") }
        a.helperWithdraw = { done.append("withdraw \($0)") }
        a.sendRemove = { done.append("unshare \($0)") }
        panels.wire(&a)
        let presses: [(String, () -> Void)] = [("hide q", { a.hideQuestion("q") }),
                                               ("withdraw 7", { a.helperWithdraw("7") }),
                                               ("unshare a@b.co", { a.sendRemove("a@b.co") }),
                                               ("sign out", { a.signOut() })]
        for (result, press) in presses {
            done = []
            press()
            XCTAssertNotNil(panels.question, result)
            XCTAssertEqual(done, [], result)
            a.cancelSheet()
            XCTAssertNil(panels.question, result)
            a.confirmDelete()
            XCTAssertEqual(done, [], "cancelled: \(result)")
            press()
            a.confirmDelete()
            XCTAssertEqual(done, [result])
        }
    }

    func testQuestionsOffAsksOnlyWithSomeWaiting() {
        let id = world.visit.openID!
        world.visit.library.update(id) { $0.questionsOn = true }
        world.engine.roomQuestionsLostIfOff = 2
        world.actions.switchQuestions()
        XCTAssertEqual(world.visit.library.room(id)?.questionsOn, true)
        XCTAssertEqual(world.panels.question?.text, "2 questions are waiting. They are cleared.")
        XCTAssertFalse(world.engine.asked.contains("questions off"))
        world.actions.confirmDelete()
        XCTAssertEqual(world.visit.library.room(id)?.questionsOn, false)
        XCTAssertTrue(world.engine.asked.contains("questions off"))
        // Back on never asks, and off with nobody waiting does not.
        world.actions.switchQuestions()
        XCTAssertNil(world.panels.question)
        world.engine.roomQuestionsLostIfOff = 0
        world.actions.toggleQuestions()
        XCTAssertNil(world.panels.question)
        XCTAssertEqual(world.visit.library.room(id)?.questionsOn, false)
    }

    /// Never sent, or run out: nothing to take back.
    func testAnInviteThatNeverWentAsksNothing() {
        var row = RoomInvitedRow(id: "7", who: "maya@zoho.com", role: .moderator, status: "")
        row.menu = [.withdraw]
        XCTAssertNotNil(RoomAskFirst.withdraw(row))
        row.id = RoomHelperOutgoing.id(row.who)
        XCTAssertNil(RoomAskFirst.withdraw(row))
        row.id = "7"
        row.menu = [.remove]
        XCTAssertNil(RoomAskFirst.withdraw(row))
    }
}

/// The engine\u{2019}s side of the Stop question: the real asker and rules, over a stand-in for the Mac.
@MainActor final class RoomStopQuestionTests: XCTestCase {
    private final class Mac: ExitAskHost {
        var asker: ExitAsker!
        var raised = 0, timers = 0, ended = 0, brought = 0
        var recording = true
        var escape: (@MainActor () -> Void)?
        func exitAskChanged(_ state: ExitAskState?) { if state != nil { raised += 1 } }
        func exitAskNow() -> Date { Date() }
        func scheduleExitAsk(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> () -> Void {
            if !EndAskRules.roomStopWaits(asker.state?.ask, roomOpen: true) { timers += 1 }
            return {}
        }
        func watchForExitDismissal(_ dismiss: @escaping @MainActor () -> Void) -> () -> Void {
            escape = dismiss
            return { [weak self] in self?.escape = nil }
        }
        /// A press of Stop, as `requestEnd` makes it in a room; the room\u{2019}s own button answers as `.stageConsole`.
        func stop(_ trigger: EndTrigger) {
            var facts = EndAskRules.Facts()
            facts.recordMode = true; facts.session = .stage; facts.recordOnlyActive = true
            facts.rolling = recording; facts.roomOpen = true
            guard case .ask(let ask, let words) = EndAskRules.resolve(.stopRecording, facts) else { return }
            if asker.isNoAnswer(ask, roomAsks: true, from: trigger) { brought += 1 }
            if asker.press(ask, words: words, roomAsks: true, from: trigger) { ended += 1; recording = false }
        }
    }

    private func mac() -> Mac {
        let mac = Mac()
        mac.asker = ExitAsker(host: mac)
        return mac
    }

    func testTheMenuBarAndTheShortcutRaiseOneQuestionAndNeverAnswerIt() {
        let mac = mac()
        mac.stop(.menuBar); mac.stop(.shortcut); mac.stop(.menuBar); mac.stop(.shortcut)
        XCTAssertEqual(mac.raised, 1)
        XCTAssertEqual(mac.ended, 0)
        XCTAssertEqual(mac.timers, 0, "it waits for its answer")
        mac.stop(.stageConsole)
        XCTAssertEqual(mac.ended, 1)
        XCTAssertNil(mac.asker.state)
    }

    func testStopAgainBringsTheQuestionForwardAndIsNeverAYes() {
        let mac = mac()
        mac.stop(.menuBar)
        XCTAssertEqual(mac.brought, 0, "the question arrives by itself the first time")
        mac.stop(.menuBar); mac.stop(.shortcut)
        XCTAssertEqual(mac.brought, 2)
        XCTAssertEqual(mac.ended, 0)
    }

    func testEndMeetingFromOutsideTheRoomIsTheRoomsCloseQuestion() {
        for trigger in EndTrigger.allCases where trigger.asks && trigger != .stageConsole && trigger != .appQuit
            && trigger != .windowClose {
            XCTAssertTrue(EndAskRules.roomClosesInstead(.endSession, from: trigger, roomOpen: true), "\(trigger)")
            XCTAssertFalse(EndAskRules.roomClosesInstead(.endSession, from: trigger, roomOpen: false), "everyday: \(trigger)")
            XCTAssertFalse(EndAskRules.roomClosesInstead(.stopRecording, from: trigger, roomOpen: true), "\(trigger)")
        }
        XCTAssertFalse(EndAskRules.roomClosesInstead(.endSession, from: .stageConsole, roomOpen: true),
                       "the room\u{2019}s own close ends that way")
        XCTAssertFalse(EndAskRules.roomClosesInstead(.quit, from: .appQuit, roomOpen: true))
    }

    func testEscapeAnswersTheDialogOnTopAndNotTheQuestionBeneath() {
        XCTAssertTrue(EndAskRules.escapeIsTheDialogs(stopWaits: true, dialogUp: true))
        XCTAssertFalse(EndAskRules.escapeIsTheDialogs(stopWaits: true, dialogUp: false))
        XCTAssertFalse(EndAskRules.escapeIsTheDialogs(stopWaits: false, dialogUp: true), "everyday keeps its Escape")
    }

    func testEscapeKeepsRecording() {
        let mac = mac()
        mac.stop(.shortcut)
        mac.escape?()
        XCTAssertNil(mac.asker.state)
        XCTAssertTrue(mac.recording)
        XCTAssertEqual(mac.ended, 0)
    }

    func testARecordingThatEndsUnderTheQuestionTakesItAway() {
        let mac = mac()
        mac.stop(.menuBar)
        mac.recording = false
        mac.asker.takeChanged(roomOpen: true)
        XCTAssertNil(mac.asker.state)
        mac.stop(.stageConsole)
        XCTAssertEqual(mac.ended, 0)
        // A take after it is asked about afresh: the old question answers nothing.
        mac.recording = true
        mac.stop(.stageConsole)
        XCTAssertEqual(mac.ended, 0)
        XCTAssertEqual(mac.raised, 2)
    }

    func testTheMacUsesTheseRules() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("App/CoordinatorController.swift"), encoding: .utf8)
        for call in ["roomAsks: roomAsks, from: trigger", "exitAsker.takeChanged(roomOpen: roomIsOpen)",
                     "EndAskRules.roomStopWaits(exitAsker.state?.ask", "return bringRoomStopForward()",
                     "return askToCloseRoomFromOutside()"] {
            XCTAssertTrue(source.contains(call), call)
        }
        let monitors = try String(contentsOf: root.appendingPathComponent("App/CoordinatorController+SessionRun.swift"),
                                  encoding: .utf8)
        XCTAssertEqual(monitors.components(separatedBy: "escapeIsTheDialogs(").count - 1, 2, "both key monitors")
    }
}

/// Deleting the room being used.
@MainActor final class RoomAskLeftoverTests: XCTestCase {
    func testDeletingTheOpenRoomSaysTheMeetingEnds() {
        XCTAssertEqual(RoomLibrary.deleteWords(linkStops: false, recordings: 1, stops: true, ends: true,
                                               disconnects: ["Maya"]),
                       "The recording is saved first. The meeting ends and Maya will be disconnected. "
                           + "Its recording stays in Recordings.")
        XCTAssertTrue(RoomLibrary.deleteWords(linkStops: false, recordings: 0, ends: true).hasPrefix("The meeting ends."))
    }
}
