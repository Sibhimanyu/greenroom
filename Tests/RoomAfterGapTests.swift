import XCTest

/// Small gaps after a take: a message nobody saw, presses that did nothing, a drive called a lost file, a Send card
/// out of nowhere, and a silent wait.
@MainActor final class RoomAfterGapTests: XCTestCase {
    private var home: URL!
    private var models: [RoomEditModel] = []

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomAfterGapTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for model in models {
            model.close()
            try await RoomEditFixtures.settle(model)
        }
        models = []
        try? FileManager.default.removeItem(at: home)
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/" + path), encoding: .utf8)
    }

    // MARK: Messages on Recordings and Watch

    func testAMessageShowsOnRecordingsAndWatch() throws {
        for page in [RoomsPage.recordings, .watch] {
            let said = RoomListToast.elsewhere(page: page, sending: false, room: nil, list: "That part was not saved.")
            XCTAssertEqual(said?.text, "That part was not saved.")
            XCTAssertNil(said?.button)
            XCTAssertEqual(said?.stays, false, "it goes as the list's does")
        }
        let room = RoomToast(text: "In the Trash.", button: "Open Trash")
        XCTAssertEqual(RoomListToast.elsewhere(page: .watch, sending: false, room: room, list: nil)?.button, "Open Trash")
        XCTAssertNil(RoomListToast.elsewhere(page: .watch, sending: false,
                                             room: RoomToast(text: "a", button: "OK"), list: nil)?.button)
        // A question with two answers is the room's own.
        XCTAssertNil(RoomListToast.elsewhere(page: .watch, sending: false,
                                             room: RoomToast(text: "a", button: "b", second: "c"), list: nil))
        // Where the list or the room already says it, not twice; over the Send card it is said on top.
        XCTAssertNil(RoomListToast.elsewhere(page: .rooms, sending: false, room: nil, list: "a"))
        XCTAssertNil(RoomListToast.elsewhere(page: .room, sending: false, room: room, list: nil))
        XCTAssertEqual(RoomListToast.elsewhere(page: .room, sending: true, room: room, list: nil)?.text, "In the Trash.")
        XCTAssertTrue(try source("RoomsScreen.swift").contains("RoomListToast.elsewhere("))
    }

    func testClosingAMessageRunsNothing() {
        let saying = RoomSaying(engine: Said(), visit: RoomVisit(engine: FakeRoom(), library: library()))
        var actions = RoomActions(), pressed = 0
        saying.later = { _, _ in }
        saying.wire(&actions)
        saying.say("One")
        XCTAssertEqual(saying.listMessage, "One")
        saying.offer("Two", button: "Open Trash") { pressed += 1 }
        actions.dismissMessage()
        XCTAssertNil(saying.listMessage)
        XCTAssertEqual(pressed, 0)
    }

    // MARK: An edit that can't be read

    func testAnUnreadableEditOffersNothingDead() async throws {
        let clip = home.appendingPathComponent("source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: 6, on: [0...2])
        let take = try RoomEditFixtures.take(from: clip, in: home.appendingPathComponent("one"))
        try Data("not an edit".utf8).write(to: RoomEditStore.url(for: take))
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { _, _, _ in })
        models.append(model)
        try await RoomEditFixtures.settle(model)
        XCTAssertNotNil(model.state.problem, "the line that says why")
        XCTAssertFalse(model.state.canChange)
        XCTAssertFalse(model.state.canTidy)
        XCTAssertFalse(model.state.canPicture)
        XCTAssertFalse(model.state.startMoves || model.state.endMoves)
        XCTAssertFalse(model.state.wordsInput.canChange)
        XCTAssertTrue(try source("Edit/RoomEditPage.swift").contains("if state.canChange {"), "Add")
        XCTAssertTrue(try source("Edit/RoomEditWordsView.swift").contains("if input.canChange {"), "Remove, Faster")
    }

    // MARK: A drive taken out

    func testATakenOutDriveIsNotCalledAMissingFile() throws {
        let gone = URL(fileURLWithPath: "/Volumes/GreenroomNoSuchDrive/Recordings/Hall/talk.mp4")
        XCTAssertEqual(RoomRecordingPlaces.problem(of: gone, saving: false, bytes: 9, seconds: 4), .away)
        XCTAssertEqual(RoomRecordingPlaces.problem(of: home.appendingPathComponent("no.mp4"), saving: false,
                                                   bytes: 9, seconds: 4), .missing)
        XCTAssertEqual(RoomShownRules.recordingProblemWords(.away), "Drive not connected")
        XCTAssertEqual(RoomShownRules.recordingOffers(.away, canEdit: true, hasLink: true, canDelete: true), [])
        XCTAssertTrue(try source("Live/RoomSessionsReader.swift").contains("RoomRecordingPlaces.problem("))
        XCTAssertTrue(try source("Live/RoomSessionsWatch.swift").contains("RoomRecordingRules.awayLine("))
    }

    // MARK: Send this part, after leaving

    func testAPartMadeAfterLeavingDoesNotOpenSend() throws {
        let take = home.appendingPathComponent("talk.mp4")
        func arrive(_ from: URL?, _ editing: String?) -> (opened: Int, said: [String]) {
            var opened = 0, said: [String] = []
            RoomSendPart.arrived(from: from, editing: editing, open: { opened += 1 }, say: { said.append($0) })
            return (opened, said)
        }
        XCTAssertEqual(arrive(take, take.path).opened, 1)
        XCTAssertEqual(arrive(nil, nil).opened, 1, "not from the editor")
        for elsewhere in [nil, "/another.mp4"] {
            XCTAssertEqual(arrive(take, elsewhere).opened, 0)
            XCTAssertEqual(arrive(take, elsewhere).said, ["The part is saved in Recordings."])
        }
        XCTAssertTrue(try source("Live/RoomSessionsPresses.swift").contains("RoomSendPart.arrived("))
    }

    // MARK: Deleting something shared with anyone

    func testTurningALinkOffIsSaidUntilItIsDone() async throws {
        let folder = home.appendingPathComponent("Hall")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let take = folder.appendingPathComponent("talk.mp4")
        try Data("x".utf8).write(to: take)
        let list = RoomRecordingList(roots: { [home = home!] in [home] }, isRecording: { $0.pathExtension == "mp4" })
        list.refresh()
        for _ in 0..<2000 where list.isReading { try await Task.sleep(nanoseconds: 500_000) }
        let service = RoomSendStandIn()
        service.anyoneOffered = true
        let sender = RoomSender { service }
        sender.settle = 0
        sender.open(.init(file: take, name: "Talk", length: 40, others: 0, received: false))
        sender.setAnyone(true)
        await sender.settled()
        let id = try XCTUnwrap(list.recordings.first?.id)
        XCTAssertNotNil(RoomSender.anyone(of: list.recordings[0].file))
        let door = Door()
        let deleter = RoomRecordingDeleter(list: list, sender: sender, door: door)
        var told: [String] = []
        var yes: (() -> Void)?
        deleter.page = .init(ask: { yes = $1 }, say: { told.append($0) }, unsay: { told.append("done: " + $0) })
        deleter.ask(id)
        try XCTUnwrap(yes)()
        XCTAssertEqual(told, ["Turning the link off\u{2026}"], "said before the wait")
        for _ in 0..<2000 where door.gone.isEmpty { try await Task.sleep(nanoseconds: 500_000) }
        XCTAssertEqual(told, ["Turning the link off\u{2026}", "done: Turning the link off\u{2026}"])
    }

    func testTheWaitStaysAndIsTakenBack() {
        var list = RoomsList(next: RoomsNext(room: SavedRoom(name: "R"), when: "", setUp: "", tags: []))
        list.message = RoomListToast.turningOff
        XCTAssertEqual(RoomListToast.current(list)?.stays, true)
        let saying = RoomSaying(engine: Said(), visit: RoomVisit(engine: FakeRoom(), library: library()))
        saying.say(RoomListToast.turningOff)
        saying.unsay(RoomListToast.turningOff)
        XCTAssertNil(saying.listMessage)
    }

    // MARK: Stand-ins

    private func library() -> RoomLibrary { RoomLibrary(folder: home) }

    private final class Said: RoomSayingEngine {
        func chooseRoomMic(_ uid: String) {}
        func retryRoomOff() {}
        func retryRoomSound() {}
        func log(_ message: String) {}
    }

    private final class Door: RoomDeleteDoor {
        var gone: [URL] = []
        func use(of folder: URL) -> RoomFolderUse { RoomFolderUse() }
        let clipFiles: @Sendable (URL) -> [URL] = { _ in [] }
        func hasCloudCopy(_ folder: String) -> Bool { false }
        func trash(folder: URL) { gone.append(folder); try? FileManager.default.removeItem(at: folder) }
        func trash(files: [URL]) { gone += files; files.forEach { try? FileManager.default.removeItem(at: $0) } }
    }
}
