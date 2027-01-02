import XCTest

/// A take in an open room, over a stand-in engine.
@MainActor final class RoomTakingTests: XCTestCase {
    private var home: URL!
    private var engine: FakeRoom!
    private var visit: RoomVisit!
    private var taking: RoomTaking!
    private var actions = RoomActions()
    private var model: RoomModel!
    private var watched: [URL] = []
    private var sent: [String] = []
    private var lists = 0
    private var file: URL { home.appendingPathComponent("take-1/room.mp4") }

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("taking-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoom()
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        model = RoomModel(room: visit.library.rooms[0])
        watched = []; sent = []; lists = 0
        taking = RoomTaking(engine: engine, visit: visit)
        taking.shown = { [unowned self] in model }
        taking.publishList = { [unowned self] in lists += 1 }
        taking.watch = { [unowned self] in watched.append($0) }
        taking.openSend = { [unowned self] in sent.append($0) }
        actions = RoomActions()
        taking.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    func testRecordPauseAndStopAfterTheQuestion() {
        actions.stop()
        XCTAssertEqual(engine.asked, [])
        actions.record()
        actions.pause()
        actions.stop()
        actions.confirmStop()
        XCTAssertEqual(engine.asked, ["record", "pause", "ask to stop", "stop"])
    }

    func testRecordIsNotTakenOnceTheRoomHasGone() {
        visit.leave()
        engine.asked = []
        actions.record()
        XCTAssertEqual(engine.asked, [])
    }

    func testTheCountdownIsTurnedOffAndComesBackAsLongAsItWas() {
        actions.toggleCountdown()
        XCTAssertEqual(engine.recordingCountdownSeconds, 0)
        actions.toggleCountdown()
        XCTAssertEqual(engine.recordingCountdownSeconds, 3)
        actions.cancelCountdown()
        XCTAssertEqual(engine.asked, ["cancel countdown"])
    }

    func testWhatWasSavedIsOnItsCardAndCanBeSent() {
        taking.took(file, seconds: 12)
        XCTAssertNotNil(visit.state.saved)
        XCTAssertEqual(visit.library.rooms[0].sessionIDs, ["take-1"])
        actions.sendSaved()
        XCTAssertNil(visit.state.saved)
        XCTAssertEqual(watched, [file])
        XCTAssertEqual(sent, [file.path])
    }

    func testEditOnTheSavedCardOpensTheRecordingInTheEditor() {
        var edited: [URL] = []
        taking.edit = { edited.append($0) }
        actions.record()
        taking.took(file, seconds: 5)
        actions.editSaved()
        XCTAssertNil(visit.state.saved)
        XCTAssertEqual(watched, [file])
        XCTAssertEqual(edited, [file])
    }

    func testAFileThatFinishesAfterTheRoomIsSaidOnRooms() {
        actions.record()
        taking.took(file, seconds: 5)
        visit.leave()
        XCTAssertEqual(visit.listSaved?.file, file)
        actions.dismissSaved()
        XCTAssertNil(visit.listSaved)
        XCTAssertGreaterThan(lists, 0)
    }

    func testARecordingStoppedForSpaceIsPutAway() {
        engine.roomStoppedWords = "Recording stopped: this Mac is full"
        engine.roomStoppedForSpace = true
        model.problem = RoomProblem(kind: .diskNearlyFull, text: "Recording stopped: this Mac is full", button: "OK")
        actions.dismissProblem()
        XCTAssertNil(engine.roomStoppedWords)
        XCTAssertFalse(engine.roomStoppedForSpace)
    }

    func testRecordInDocumentsRecordsThereAndClearsTheLine() {
        engine.roomStoppedWords = "The folder is gone"
        taking.recordInDocuments()
        XCTAssertTrue(engine.roomNextInDocuments)
        XCTAssertNil(engine.roomStoppedWords)
        XCTAssertEqual(engine.asked, ["record"])
    }

    func testAFileThatCantBeReadIsSaidWhereSavedWouldBeAndPutAway() {
        var hidden = 0
        taking.hideList = { hidden += 1 }
        taking.took(file, seconds: 0)
        XCTAssertNil(visit.state.saved)
        XCTAssertEqual(visit.state.notSavedFile, file)
        XCTAssertEqual(hidden, 1)
        actions.dismissSaved()
        XCTAssertNil(visit.state.notSavedFile)
    }

    func testOKPutsTheLostMicrophonesLineAway() {
        engine.roomMicLost = "Lapel"
        model.problem = RoomProblem(kind: .recordFailed, text: "Lapel was disconnected. Recording with Built-in.", button: "OK")
        actions.dismissProblem()
        XCTAssertTrue(engine.roomMicLostPutAway)
    }
}
