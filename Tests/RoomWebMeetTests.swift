import XCTest

/// Where the web meets the Mac\u{2019}s own features (day 26, part W): the problem line, the waiting card, what became of a
/// recording.
@MainActor final class RoomWebMeetTests: XCTestCase {
    private var answered: [RoomShareChoice] = []

    private var actions: RoomActions {
        var a = RoomActions()
        a.shareAsk = { self.answered.append($0) }
        return a
    }

    private func room() -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.phase = .live
        m.room.setup = { var s = RoomSetup(); s.share = RoomKeptShare(what: .screen, display: "d1", name: "Keynote"); return s }()
        return m
    }

    private let facts = RoomShareFacts(displays: [RoomShareDisplay(id: "d1", name: "Keynote", isMain: true)])

    private func controls(_ m: RoomModel, facts: RoomShareFacts? = nil) -> CoHostRules.WebRoom {
        RoomWebControls.make(m, hostName: "Ada", share: RoomWebControls.share(m, facts: facts ?? self.facts))
    }

    private var card: RoomShareCard {
        var card = RoomShareCard(title: RoomShareAsk.withRecording, what: "Keynote")
        card.main = .start
        card.others = [.recordWithout, .notNow]
        card.owes = true
        return card
    }

    private func press(_ command: CoHostRules.RoomCommand, _ role: String = "operator", owner: Bool = false,
                       in m: RoomModel) -> CoHostRules.RoomOutcome {
        RoomWebControls.perform(command, from: .init(role: role, owner: owner), model: m, hostName: "Ada",
                                share: RoomWebControls.share(m, facts: facts), actions: actions)
    }

    // MARK: The waiting card

    func testTheWaitingCardGoesWithItsWordsAndButtons() throws {
        var m = room()
        m.shareAsk = card
        let now = controls(m)
        let ask = try XCTUnwrap(now.ask)
        XCTAssertEqual([ask.title, ask.what], [RoomShareAsk.withRecording, "Keynote"])
        XCTAssertTrue(ask.record)
        XCTAssertEqual(ask.buttons.map(\.id), ["start", "recordWithout", "notNow"])
        XCTAssertEqual(ask.buttons.map(\.title), ["Start", "Record without sharing", "Not now"])
        XCTAssertEqual(ask.buttons.map { $0.main == true }, [true, false, false])
        XCTAssertTrue(now.can.contains("shareAsk"))
        XCTAssertNil(controls(room()).ask)
        XCTAssertFalse(controls(room()).can.contains("shareAsk"))
    }

    func testOnlyWhatNeedsNothingAtTheMacIsOffered() throws {
        var m = room()
        var asked = card
        asked.main = .chooseWindow
        asked.others = [.wholeScreen, .recordWithout, .notNow]
        m.shareAsk = asked
        XCTAssertEqual(controls(m).ask?.buttons.map(\.id), ["wholeScreen", "recordWithout", "notNow"])
        // macOS has not let the screen be recorded: Start would ask for that on the Mac.
        m.shareAsk = card
        var shut = facts
        shut.allowed = false
        XCTAssertEqual(controls(m, facts: shut).ask?.buttons.map(\.id), ["recordWithout", "notNow"])
        // "Start recording?" shares nothing, so nothing is in its way.
        var record = card
        record.title = RoomShareAsk.recordTitle
        record.others = [.notNow]
        m.shareAsk = record
        XCTAssertEqual(controls(m, facts: shut).ask?.buttons.map(\.id), ["start", "notNow"])
    }

    func testAnAnswerGoesTheCardsOwnWayAndOnlyForTheCardThatIsUp() throws {
        var m = room()
        m.shareAsk = card
        let id = try XCTUnwrap(controls(m).ask?.id)
        XCTAssertEqual(press(.shareAnswer(id, "start"), in: m), .done)
        XCTAssertEqual(press(.shareAnswer(id, "notNow"), owner: true, in: m), .done)
        XCTAssertEqual(answered, [.start, .notNow])
        XCTAssertEqual(press(.shareAnswer(id, "start"), "moderator", in: m), .refused(RoomWebControls.operatorOnly))
        XCTAssertEqual(press(.shareAnswer("q.old", "start"), in: m), .refused(RoomWebControls.changed))
        XCTAssertEqual(press(.shareAnswer(id, "share"), in: m), .refused(RoomWebControls.changed))
        // Answered on the Mac: nothing is left to press.
        XCTAssertEqual(press(.shareAnswer(id, "start"), in: room()), .refused(RoomWebControls.cannot))
        XCTAssertEqual(answered, [.start, .notNow])
        XCTAssertEqual(CoHostRules.RoomCommand.decode(type: "shareAnswer", args: ["askId": id, "choice": "recordWithout"]),
                       .shareAnswer(id, "recordWithout"))
        XCTAssertNil(CoHostRules.RoomCommand.decode(type: "shareAnswer", args: ["askId": id, "choice": "chooseWindow"]))
    }

    // MARK: The problem line

    func testTheProblemLineIsTheMacsAndGoesWhenItGoes() {
        var m = room()
        XCTAssertNil(controls(m).alert)
        m.problem = RoomProblem(kind: .diskNearlyFull, text: "Disk space for 3 more minutes", button: "OK",
                                away: "Disk space for 3 more minutes")
        XCTAssertEqual(controls(m).alert, "Disk space for 3 more minutes")
        // A line with a person\u{2019}s name in it is not for a phone.
        m.problem = RoomProblem(kind: .guestLost, text: "Maya is no longer here.", button: "OK")
        XCTAssertNil(controls(m).alert)
        m.problem = nil
        m.notice = RoomPictureNotice(kind: .cameraBlocked, title: "Greenroom can\u{2019}t use the camera", text: "")
        XCTAssertEqual(controls(m).alert, "Greenroom can\u{2019}t use the camera")
    }

    private func line(_ change: (inout RoomScreenFacts) -> Void, trouble: [RoomProblem] = []) -> RoomProblem? {
        var facts = RoomScreenFacts()
        facts.isUp = true
        facts.isRecording = true
        change(&facts)
        var battery = RoomBattery()
        return RoomModel.problemLine(SavedRoom(name: "Hall"), facts, guests: .none, guestsWhy: nil, trouble: trouble,
                                     battery: &battery)
    }

    func testNoFileFolderOrDeviceNameLeavesTheMac() {
        let started = line { $0.takeFailure = "The file \u{201C}Ada Lane.mp4\u{201D} couldn\u{2019}t be saved in /Users/ada." }
        XCTAssertEqual(started?.away, "Recording didn\u{2019}t start.")
        XCTAssertEqual(line { $0.takeFailure = "The microphone sends no sound." }?.away,
                       "Recording didn\u{2019}t start. The microphone sends no sound.")
        let stopped = line {
            $0.stoppedWords = "Recording stopped: Ada\u{2019}s Drive is full. What you recorded is saved."
            $0.stoppedOffersDocuments = true
        }
        XCTAssertEqual(stopped?.away, "Recording stopped: the recording folder can\u{2019}t be used. What you recorded is saved.")
        XCTAssertEqual(line { $0.folderWords = "Ada\u{2019}s Drive isn\u{2019}t connected. This recording is saved in Documents." }?.away,
                       "This recording is saved in Documents.")
        XCTAssertEqual(line { $0.stoppedWords = RoomTakeRules.stoppedWords(full: true, saved: true) }?.away,
                       RoomTakeRules.stoppedWords(full: true, saved: true))
        XCTAssertEqual(line { $0.spaceMinutes = 3 }?.away, "Disk space for 3 more minutes")

        var trouble = RoomTrouble()
        var f = RoomTrouble.Facts()
        f.cameraGone = "Ada\u{2019}s iPhone"
        XCTAssertEqual(trouble.problems(f).first?.away, "The camera is unplugged. Plug it back in, or pick another camera.")
        f = RoomTrouble.Facts()
        f.micBlocked = true
        XCTAssertEqual(trouble.problems(f).first?.away, "Greenroom can\u{2019}t hear you.")
    }

    // MARK: After Stop

    func testSavedOnlyOnceTheMacHasSavedIt() {
        var m = room()
        XCTAssertNil(controls(m).saved)
        m.justSaved = RoomSavedTake(seconds: 754, line: "Hall, today", id: "/Users/ada/Movies/Hall/a.mp4")
        let saved = controls(m).saved
        XCTAssertEqual(saved?.seconds, 754)
        XCTAssertNil(saved?.failed)
        XCTAssertFalse(saved?.id.contains("/") ?? true, "a file\u{2019}s path never leaves the Mac")
        m.recording = RoomTake(seconds: 1, paused: false)
        XCTAssertNil(controls(m).saved)
        m.recording = nil
        m.justSaved?.problem = .damaged
        XCTAssertEqual(controls(m).saved?.failed, true)
        m.justSaved?.problem = .missing
        XCTAssertNil(controls(m).saved, "moved since: nothing is said")
        m.justSaved = nil
        m.notSaved = true
        XCTAssertEqual(controls(m).saved?.failed, true)
    }

    func testAFileThatPlaysNothingIsNotSavedAndANewTakeEndsTheOldWords() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("meet-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let engine = RoomVisitTests.FakeRoomEngine()
        let library = RoomLibrary(folder: home, firstName: "Hall")
        let visit = RoomVisit(engine: engine, library: library)
        XCTAssertTrue(visit.open(library.rooms[0].id))
        XCTAssertTrue(visit.start(library.rooms[0]))
        engine.up()
        let file = home.appendingPathComponent("Hall take/take.mp4")
        visit.keep(file.deletingLastPathComponent())
        _ = visit.took(file, seconds: 12)
        XCTAssertNotNil(visit.state.saved)
        // A take the room started by itself, not by the Record press.
        engine.roomFacts.isRecording = true
        visit.settle()
        XCTAssertNil(visit.state.saved)
        engine.roomFacts.isRecording = false
        visit.settle()
        _ = visit.took(file, seconds: 0)
        XCTAssertTrue(visit.state.notSaved)
        XCTAssertNil(visit.state.saved)
    }
}
