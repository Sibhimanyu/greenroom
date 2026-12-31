import XCTest

final class RoomControlsTests: XCTestCase {
    private func model() -> RoomModel {
        RoomModel(room: SavedRoom(name: "Monday"))
    }

    // MARK: Keys

    func testKeysAreTheDrawnOnesAndNoTwoShareAKey() {
        let front = RoomKey.allCases.filter(\.hasCommandKey)
        XCTAssertEqual(front.map(\.keys),
                       ["\u{2318}R", "\u{2318}B", "\u{2318}D", "\u{2318}E", "\u{21E7}\u{2318}S", "\u{2318}L", "\u{2318}\u{2192}"])
        XCTAssertEqual(Set(front.map(\.keys)).count, front.count)
        XCTAssertEqual(RoomKey.allCases.filter { !$0.hasCommandKey }.map(\.keys), Array(repeating: "", count: RoomKey.allCases.count - front.count))
        XCTAssertEqual(RoomKey.allCases.filter(\.shift), [.share], "Command-S alone shares nothing")
        XCTAssertEqual(RoomKey.share.spoken, "Command Shift S")
    }

    func testKeysWorkWhileARoomIsOpenButNeverWhileTypingOrAsked() {
        XCTAssertTrue(RoomKeyRules.allowed(roomOpen: true, typing: false, dialogUp: false))
        XCTAssertFalse(RoomKeyRules.allowed(roomOpen: false, typing: false, dialogUp: false))
        XCTAssertFalse(RoomKeyRules.allowed(roomOpen: true, typing: true, dialogUp: false))
        XCTAssertFalse(RoomKeyRules.allowed(roomOpen: true, typing: false, dialogUp: true))
    }

    func testStopWorksUnderEveryNoticeAndTheOtherKeysUnderAllButARoomNotUp() {
        var pressed: [String] = []
        var actions = RoomActions()
        actions.stop = { pressed.append("stop") }
        actions.setMic = { _ in pressed.append("mic") }
        actions.setCamera = { _ in pressed.append("camera") }
        for kind in [RoomPictureNotice.Kind.opening, .cameraBlocked, .waitingForShare, .gettingCallReady, .failed, .cameraOff] {
            var m = model()
            m.phase = .live
            m.recording = RoomTake(seconds: 4)
            m.notice = RoomPictureNotice(kind: kind, title: "", text: "")
            m.isBusy = "Just a moment"
            pressed = []
            for key in [RoomKey.record, .mute, .camera] { RoomKeyRules.press(key, in: m, actions: actions)?() }
            XCTAssertEqual(pressed, ["stop", "mic", "camera"], kind.rawValue)
        }
        var opening = model()
        opening.phase = .opening
        XCTAssertNil(RoomKeyRules.press(.mute, in: opening, actions: actions))
        XCTAssertNil(RoomKeyRules.press(.record, in: opening, actions: actions))
    }

    func testNextQuestionGoesThroughAllOfThemInThePanelsOrder() {
        var questions = [("low", 1), ("top", 9), ("mid", 4), ("tie", 4)].map {
            RoomQuestionLine(id: $0.0, text: "", asker: "", votes: $0.1)
        }
        XCTAssertEqual(RoomKeyRules.panelOrder(questions).map(\.id), ["top", "mid", "tie", "low"])
        var shown: [String] = []
        for _ in 0..<5 {
            let next = RoomKeyRules.nextQuestion(questions)!
            shown.append(next)
            for i in questions.indices { questions[i].isOnScreen = questions[i].id == next }
        }
        XCTAssertEqual(shown, ["top", "mid", "tie", "low", "top"])
        XCTAssertNil(RoomKeyRules.nextQuestion([RoomQuestionLine(id: "1", text: "", asker: "", votes: 0, isOnScreen: true)]))
    }

    func testAKeyPressesWhatTheRoomWouldAndNothingWhenThereIsNothingToDo() {
        var pressed: [String] = []
        var actions = RoomActions()
        actions.record = { pressed.append("record") }
        actions.stop = { pressed.append("stop") }
        actions.cancelCountdown = { pressed.append("cancel") }
        actions.letIn = { pressed.append("in:\($0)") }
        actions.putOnScreen = { pressed.append("show:\($0)") }
        actions.markMoment = { pressed.append("mark") }
        var m = model()
        func press(_ key: RoomKey) { RoomKeyRules.press(key, in: m, actions: actions)?() }

        press(.letIn); press(.nextQuestion); press(.mark)
        XCTAssertEqual(pressed, [], "nobody waiting, nothing asked, not recording")
        press(.record)
        m.countdown = 3; press(.record)
        m.countdown = nil; m.recording = RoomTake(seconds: 4)
        m.room.questionsOn = true
        m.knocks = [RoomKnock(id: "a", name: "Maya", detail: ""), RoomKnock(id: "b", name: "Omar", detail: "")]
        m.questions = [RoomQuestionLine(id: "1", text: "", asker: "", votes: 0, isOnScreen: true),
                       RoomQuestionLine(id: "2", text: "", asker: "", votes: 0)]
        press(.record); press(.letIn); press(.nextQuestion); press(.mark)
        XCTAssertEqual(pressed, ["record", "cancel", "stop", "in:a", "show:2", "mark"])
        m.recording = nil; m.isBusy = "Saving"
        XCTAssertNil(RoomKeyRules.press(.record, in: m, actions: actions))
    }

    // MARK: One window

    func testAWindowThatLeavesTheScreenIsSaidUnlessYouWentToAnotherDesktop() {
        var watch = RoomWindowWatch()
        watch.look(onScreen: false, movedDesktop: false)
        XCTAssertFalse(watch.isOutOfSight, "picked on another desktop: the capture follows it")
        watch.look(onScreen: true, movedDesktop: false)
        watch.look(onScreen: false, movedDesktop: true)
        XCTAssertFalse(watch.isOutOfSight)
        watch.look(onScreen: true, movedDesktop: true)
        watch.look(onScreen: false, movedDesktop: false)
        XCTAssertTrue(watch.isOutOfSight)
        watch.look(onScreen: false, movedDesktop: true)
        XCTAssertTrue(watch.isOutOfSight, "still minimised wherever you are")
        watch.look(onScreen: true, movedDesktop: false)
        XCTAssertFalse(watch.isOutOfSight)
    }

    // MARK: Speed

    func testThePictureIsDrawnOnlyWhereItCanBeSeen() {
        var demand = RoomPictureDemand()
        let room = UUID()
        XCTAssertFalse(demand.wanted, "no picture")
        demand.show(room)
        XCTAssertTrue(demand.wanted)
        demand.saw(room, false)
        XCTAssertFalse(demand.wanted, "the window is hidden")
        demand.barUp = true
        XCTAssertTrue(demand.wanted, "the bar shows it")
        demand.barUp = false
        demand.saw(room, true)
        XCTAssertTrue(demand.wanted, "shown again")
    }

    func testOnePictureLeavingDoesNotStopTheOther() {
        for panelFirst in [true, false] {
            var demand = RoomPictureDemand()
            let room = UUID(), panel = UUID()
            demand.show(room)
            demand.show(panel)
            let (first, other) = panelFirst ? (panel, room) : (room, panel)
            // As it happens on a page: it goes, and then its window probe says it cannot be seen.
            demand.gone(first)
            demand.saw(first, false)
            XCTAssertTrue(demand.wanted)
            demand.saw(other, false)
            XCTAssertFalse(demand.wanted)
            demand.saw(other, true)
            demand.gone(other)
            demand.saw(other, false)
            XCTAssertFalse(demand.wanted)
        }
    }

    func testThePanelOutBackAndClosedLeavesTheRoomsPictureRunning() {
        var demand = RoomPictureDemand()
        let room = UUID(), card = UUID(), window = UUID()
        demand.show(room)
        demand.show(card)
        // Popped out: the window's picture comes, the card's goes.
        demand.show(window)
        demand.gone(card)
        demand.saw(card, false)
        XCTAssertTrue(demand.wanted)
        demand.saw(room, false)
        XCTAssertTrue(demand.wanted, "the panel's own window is seen")
        demand.saw(room, true)
        // Put back, then closed.
        demand.show(card)
        demand.saw(card, true)
        demand.gone(window)
        demand.saw(window, false)
        demand.gone(card)
        demand.saw(card, false)
        XCTAssertTrue(demand.wanted)
    }

    // MARK: Marks and extra microphones

    func testAMarkIsALineInTheRecordingsNotesAtItsPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertTrue(RoomMarks.add(atMs: 65_000, in: folder))
        XCTAssertTrue(ScreenroomNotesFile.append(ScreenroomNote(atMs: 1_000, text: "hello", markedAt: Date()), in: folder))
        XCTAssertTrue(RoomMarks.add(atMs: 12_500, in: folder))
        XCTAssertEqual(RoomMarks.times(in: folder), [12.5, 65])
        XCTAssertEqual(ScreenroomNotesFile.load(in: folder).count, 3)
    }

    func testAnExtraMicrophoneGoesIntoTheMixAsOneChannel() {
        XCTAssertEqual(ExtraMicRules.mono([0.5, 0.25, -1, 1]), [0.375, 0])
    }
}
