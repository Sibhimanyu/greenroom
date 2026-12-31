import XCTest

/// End and Stop recording confirm where they were pressed: the rules, with a clock in hand.
@MainActor final class RoomConfirmTests: XCTestCase {
    private var time = Date(timeIntervalSince1970: 1000)
    private var voiceOver = false
    private var waits: [(at: Date, run: () -> Void, off: Bool)] = []
    private var keptGoing = 0

    private lazy var keeper: RoomConfirmKeeper = {
        let made = RoomConfirmKeeper(now: { [unowned self] in time }, voiceOver: { [unowned self] in voiceOver },
                                     later: { [unowned self] seconds, action in
            let index = waits.count
            waits.append((time.addingTimeInterval(seconds), action, false))
            return { [unowned self] in waits[index].off = true }
        })
        made.keepGoing = { [unowned self] in keptGoing += 1 }
        return made
    }()

    private func pass(_ seconds: TimeInterval) {
        time = time.addingTimeInterval(seconds)
        for i in waits.indices where !waits[i].off && waits[i].at <= time {
            waits[i].off = true
            waits[i].run()
        }
    }

    // MARK: The clock

    func testSixSecondsThenItKeepsGoingAndNothingElse() throws {
        XCTAssertNotNil(keeper.follow(.endRoom))
        pass(5.9)
        XCTAssertEqual(keptGoing, 0)
        XCTAssertNotNil(keeper.confirm)
        pass(0.2)
        XCTAssertEqual(keptGoing, 1)
        XCTAssertNil(keeper.confirm)
    }

    func testTheSameQuestionKeepsItsTime() throws {
        let first = try XCTUnwrap(keeper.follow(.stopRecording))
        pass(3)
        XCTAssertEqual(keeper.follow(.stopRecording), first)
        pass(3.1)
        XCTAssertEqual(keptGoing, 1)
    }

    func testAnAnsweredQuestionsClockNeverFires() {
        _ = keeper.follow(.endRoom)
        XCTAssertNil(keeper.follow(nil))
        pass(10)
        XCTAssertEqual(keptGoing, 0)
    }

    func testAnotherQuestionStartsAgain() throws {
        _ = keeper.follow(.stopRecording)
        pass(4)
        let end = try XCTUnwrap(keeper.follow(.endRoom))
        XCTAssertEqual(end.since, time)
        pass(4)
        XCTAssertEqual(keptGoing, 0, "the Stop clock was taken off")
    }

    func testVoiceOverGivesTwentySeconds() {
        voiceOver = true
        XCTAssertEqual(keeper.follow(.endRoom)?.wait, 20)
        pass(19)
        XCTAssertEqual(keptGoing, 0)
        pass(1.1)
        XCTAssertEqual(keptGoing, 1)
    }

    // MARK: The answers

    func testADoubleClickIsNoAnswer() throws {
        let asked = try XCTUnwrap(keeper.follow(.endRoom))
        XCTAssertFalse(asked.takes(now: time))
        XCTAssertFalse(asked.takes(now: time.addingTimeInterval(0.39)))
        XCTAssertTrue(asked.takes(now: time.addingTimeInterval(0.4)))
    }

    func testOnlyTheSameShortcutAgainConfirmsAndOnlyAfterAMoment() throws {
        let end = try XCTUnwrap(keeper.follow(.endRoom))
        for key in RoomKey.allCases {
            XCTAssertFalse(RoomConfirmRules.answers(key, end, now: time), "\(key) at once")
            XCTAssertEqual(RoomConfirmRules.answers(key, end, now: time.addingTimeInterval(1)), key == .end, "\(key)")
        }
        let stop = try XCTUnwrap(keeper.follow(.stopRecording))
        for key in RoomKey.allCases {
            XCTAssertEqual(RoomConfirmRules.answers(key, stop, now: time.addingTimeInterval(1)), key == .record, "\(key)")
        }
        XCTAssertFalse(RoomConfirmRules.answers(.end, nil, now: time))
    }

    // MARK: The drain

    func testTheRedOnlyEverShrinks() {
        let since = time
        var last = 2.0
        for step in 0...70 {
            let left = RoomConfirmRules.drained(since: since, wait: 6, now: since.addingTimeInterval(Double(step) / 10),
                                                reduceMotion: false)
            XCTAssertLessThanOrEqual(left, last)
            last = left
        }
        XCTAssertEqual(last, 0)
        XCTAssertEqual(RoomConfirmRules.drained(since: since, wait: 6, now: since.addingTimeInterval(3), reduceMotion: false), 0.5)
    }

    func testReduceMotionStepsOnceASecond() {
        let at = { [time] (t: Double) in
            RoomConfirmRules.drained(since: time, wait: 6, now: time.addingTimeInterval(t), reduceMotion: true)
        }
        XCTAssertEqual(at(0.9), 1)
        XCTAssertEqual(at(1.0), at(1.9))
        XCTAssertLessThan(at(2.0), at(1.9))
    }

    // MARK: Where the red one goes

    func testTheRedOneCoversWhatWasPressed() {
        for width in [320.0, 420, 560, 760] {
            var at = 0.0
            while at + 36 <= width {
                for size in [36.0, 72, 130] where at + size <= width {
                    let l = RoomConfirmRules.layout(width: width, pressed: at...(at + size))
                    XCTAssertLessThanOrEqual(l.confirmFrom, at, "\(width) \(at) \(size)")
                    XCTAssertGreaterThanOrEqual(l.confirmTo, at + size, "\(width) \(at) \(size)")
                    XCTAssertGreaterThanOrEqual(l.confirmTo - l.confirmFrom, 88 - 0.001)
                    XCTAssertGreaterThanOrEqual(l.confirmFrom, 0)
                    XCTAssertLessThanOrEqual(l.confirmTo, width)
                    XCTAssertEqual(l.wordsBefore, l.confirmFrom >= width - l.confirmTo)
                }
                at += 13
            }
        }
    }

    func testEndAtTheRightPutsTheWordsLeftAndStopNearTheLeftPutsThemRight() {
        XCTAssertTrue(RoomConfirmRules.layout(width: 600, pressed: 530...590).wordsBefore)
        XCTAssertFalse(RoomConfirmRules.layout(width: 600, pressed: 130...230).wordsBefore)
        let nowhere = RoomConfirmRules.layout(width: 600, pressed: nil)
        XCTAssertEqual(nowhere.confirmTo, 594)
        XCTAssertTrue(nowhere.wordsBefore)
    }

    // MARK: The words

    func testTheWordsSayWhatIsLost() {
        let end = RoomConfirmRules.endWords(people: ["Maya"], others: true, meeting: true, recording: true, unsaved: false)
        XCTAssertEqual(end.title, "End the room?")
        XCTAssertEqual(end.details, ["Maya will be disconnected. The recording is saved first.", "Maya will be disconnected."])
        XCTAssertEqual([end.keep, end.confirm], ["Keep going", "End"])
        let changes = RoomConfirmRules.endWords(people: [], others: false, meeting: false, recording: false, unsaved: true)
        XCTAssertEqual(changes.details, [RoomAskFirst.unsavedLost])
        XCTAssertEqual(RoomConfirmRules.endWords(people: [], others: false, meeting: false, recording: false,
                                                 unsaved: false).details, [])
        let stop = RoomConfirmRules.stopWords(seconds: 724)
        XCTAssertEqual([stop.title, stop.keep, stop.confirm], ["Stop recording?", "Keep recording", "Stop"])
        XCTAssertEqual(stop.details, ["12:04 so far. It is saved.", "12:04 so far."])
    }

    func testTheWordsFollowTheRoom() throws {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        XCTAssertEqual(m.confirmWords(.endRoom).details, [])
        m.disconnectsNames = ["Maya"]
        m.disconnectsRemote = true
        XCTAssertEqual(m.confirmWords(.endRoom).details, ["Maya will be disconnected."])
        m.recording = RoomTake(seconds: 5)
        XCTAssertEqual(m.confirmWords(.stopRecording).details.last, "0:05 so far.")
    }

    func testBacksQuestionGoesWhenThereIsNothingLeftToLose() {
        XCTAssertTrue(RoomConfirmRules.stillAsks(fromBack: false, recording: false, people: false, meeting: false, unsaved: false))
        XCTAssertFalse(RoomConfirmRules.stillAsks(fromBack: true, recording: false, people: false, meeting: false, unsaved: false))
        XCTAssertTrue(RoomConfirmRules.stillAsks(fromBack: true, recording: false, people: true, meeting: false, unsaved: false))
    }

    func testARowDrawsOnlyItsOwnQuestion() {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.sheet = .close
        m.confirm = keeper.follow(.endRoom)
        XCTAssertNotNil(m.confirmUp(back: false))
        XCTAssertNil(m.confirmUp(back: true))
        m.confirm?.fromBack = true
        XCTAssertNotNil(m.confirmUp(back: true))
        XCTAssertNil(m.confirmUp(back: false))
        m.sheet = nil
        XCTAssertNil(m.confirmUp(back: true), "no question, nothing drawn")
        XCTAssertNil(RoomConfirmRules.kind(.endCall(title: "", text: "")))
    }

    // MARK: In a room

    private func openRoom() throws -> RoomWorld {
        let world = try RoomWorld()
        let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
        XCTAssertTrue(world.visit.open(id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
        world.engine.roomFacts.isLive = true
        world.engine.roomFacts.isSettled = true
        world.engine.oneLinkIsInUse = true
        world.engine.roomFacts.isCall = true
        world.beat.run()
        return world
    }

    func testEndAsksInTheToolbarAndBackInTheHeader() throws {
        let world = try openRoom()
        defer { world.remove() }
        world.actions.askToClose()
        XCTAssertEqual(world.current?.sheet, .close)
        XCTAssertEqual(world.current?.closeFromBack, false)
        world.actions.cancelSheet()
        world.actions.showRooms()
        XCTAssertEqual(world.current?.closeFromBack, true)
        world.actions.askToClose()
        XCTAssertEqual(world.current?.closeFromBack, false, "End while Back asks is the toolbar\u{2019}s")
    }

    /// What running out of time does: the toolbar back, the room and the take as they were.
    func testRunningOutNeverEndsAnything() throws {
        let world = try openRoom()
        defer { world.remove() }
        world.actions.askToClose()
        keeper.keepGoing = { world.actions.cancelSheet() }
        _ = keeper.follow(RoomConfirmRules.kind(world.current?.sheet))
        pass(7)
        XCTAssertNil(world.current?.sheet)
        XCTAssertNotNil(world.visit.openID)
        XCTAssertFalse(world.engine.asked.contains("close"))
    }

    // MARK: Colours

    func testWhiteReadsOnBothReds() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/GreenroomApp.swift")
        let source = try String(contentsOf: app, encoding: .utf8)
        var reds: [Double] = []
        for name in ["redFull", "redDrained"] {
            let start = try XCTUnwrap(source.range(of: "static let \(name) = fixed(0x"))
            let hex = try XCTUnwrap(Int(source[start.upperBound...].prefix(6), radix: 16))
            let light = [16, 8, 0].map { shift -> Double in
                let c = Double((hex >> shift) & 255) / 255
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            let l = 0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2]
            XCTAssertGreaterThanOrEqual(1.05 / (l + 0.05), 4.5, name)
            reds.append(l)
        }
        XCTAssertLessThan(reds[0], reds[1], "the wait left is the deeper red")
    }
}
