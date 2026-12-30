import XCTest

/// Adding a recording and making a part, with the editor's page gone (night 3, round 11): they carry on, and only
/// Quit and Delete stop them, each saying so. Made-up recordings in a temporary folder; no window.
@MainActor final class RoomEditAwayTests: XCTestCase {
    private var folder: URL!
    private var models: [RoomEditModel] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditAwayTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for model in models {
            RoomEditModel.stopWork(with: model.take)
            model.close()
            try await RoomEditFixtures.settle(model)
        }
        models = []
        try? FileManager.default.removeItem(at: folder)
    }

    private func take(_ name: String) async throws -> URL {
        let clip = folder.appendingPathComponent("\(name)-source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: 4, on: [])
        return try RoomEditFixtures.take(from: clip, in: folder.appendingPathComponent(name))
    }

    private func open(_ take: URL) async throws -> RoomEditModel {
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { _, _, _ in })
        models.append(model)
        try await RoomEditFixtures.settle(model)
        return model
    }

    private func joined(_ take: URL) -> Int { RoomEditRender.rooms(for: take).changes.filter { $0.kind == .join }.count }

    private func adding(_ other: URL, to model: RoomEditModel) {
        model.chooseFile = { _, _ in other }
        model.actions.addRecording()
    }

    private func gone(_ model: RoomEditModel) async throws {
        for _ in 0..<400 where !model.closed { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertTrue(model.closed)
        try await RoomEditFixtures.settle(model)
    }

    func testThePageGoingLetsTheAddingFinishAndThenEndsTheEditor() async throws {
        let first = try await take("first"), second = try await take("second")
        let model = try await open(first)
        adding(second, to: model)
        XCTAssertNotNil(RoomEditModel.quitLoses)
        model.pageLeft()
        XCTAssertFalse(model.closed, "it carries on")
        try await gone(model)
        XCTAssertEqual(joined(first), 1)
        XCTAssertNil(RoomEditModel.quitLoses)
        XCTAssertNil(RoomEditModel.kept(for: first))
    }

    func testEditAgainShowsTheEditorStillAtWork() async throws {
        let first = try await take("first"), second = try await take("second")
        let model = try await open(first)
        adding(second, to: model)
        model.pageLeft()
        XCTAssertTrue(RoomEditModel.kept(for: first) === model)
        XCTAssertNil(RoomEditModel.kept(for: second))
        try await RoomEditFixtures.settle(model)
        XCTAssertEqual(joined(first), 1)
        XCTAssertFalse(model.closed, "on screen again: it stays")
    }

    func testWithNothingAtWorkThePageGoingEndsItAsBefore() async throws {
        let model = try await open(try await take("first"))
        model.pageLeft()
        XCTAssertTrue(model.closed)
    }

    func testARefusalWithThePageGoneIsStillSaid() async throws {
        let first = try await take("first")
        let model = try await open(first)
        var said: [String] = []
        model.saidAway = { title, _ in said.append(title) }
        let missing = folder.appendingPathComponent("not-there.mp4")
        adding(missing, to: model)
        model.pageLeft()
        try await gone(model)
        XCTAssertEqual(said, ["The recording was not added"])
        XCTAssertEqual(joined(first), 0)
    }

    func testDeletingEitherRecordingStopsTheAdding() async throws {
        let first = try await take("first"), second = try await take("second")
        let model = try await open(first)
        adding(second, to: model)
        XCTAssertTrue(RoomEditModel.isAtWork(with: first))
        XCTAssertTrue(RoomEditModel.isAtWork(with: second))
        RoomEditModel.stopWork(with: second)
        try await RoomEditFixtures.settle(model)
        XCTAssertEqual(joined(first), 0)
        XCTAssertFalse(model.closed, "its own recording is still there")

        adding(second, to: model)
        model.pageLeft()
        RoomEditModel.stopWork(with: first)
        XCTAssertTrue(model.closed)
        XCTAssertFalse(RoomEditModel.isAtWork(with: first))
        XCTAssertNil(RoomEditModel.quitLoses)
        try await RoomEditFixtures.settle(model)
        XCTAssertEqual(joined(first), 0)
    }

    func testAPartBeingMadeCarriesOnWithThePageGone() async throws {
        let first = try await take("first")
        let model = try await open(first)
        model.actions.pick(0.5...2.5)
        model.actions.openSendPart()
        let target = folder.appendingPathComponent("part.mp4")
        model.chooseSave = { _ in target }
        var said: [String] = []
        model.saidAway = { title, _ in said.append(title) }
        model.actions.sendFile()
        XCTAssertEqual(RoomEditModel.quitLoses, "The part you\u{2019}re making won\u{2019}t be saved.")
        model.pageLeft()
        try await gone(model)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(said, ["Copy saved"])
        XCTAssertNil(RoomEditModel.quitLoses)
    }

    private func making(_ model: RoomEditModel) {
        model.actions.pick(0.5...3.5)
        model.actions.openSendPart()
        let target = folder.appendingPathComponent("\(UUID().uuidString).mp4")
        model.chooseSave = { _ in target }
        model.actions.sendFile()
        XCTAssertNotNil(model.state.sendPart?.busy)
    }

    /// Cancel, and the page left before or after the cancelled work has ended: nothing stays held.
    func testACancelledPartNeverKeepsItsEditor() async throws {
        let first = try await take("first")
        for (pause, leaveFirst) in [(0, false), (20, false), (150, false), (0, true)] as [(UInt64, Bool)] {
            var model: RoomEditModel? = RoomEditModel(take: first, name: "Made up", done: {}, sendPart: { _, _, _ in })
            weak var held = model
            try await RoomEditFixtures.settle(model!)
            making(model!)
            if leaveFirst {
                model!.pageLeft()
                XCTAssertTrue(RoomEditModel.kept(for: first) === model, "shown again, to press Cancel")
            }
            try await Task.sleep(nanoseconds: pause * 1_000_000)
            model!.actions.cancelSend()
            model!.pageLeft()
            XCTAssertTrue(model!.closed)
            XCTAssertFalse(RoomEditModel.isAtWork(with: first))
            XCTAssertNil(RoomEditModel.quitLoses)
            try await RoomEditFixtures.settle(model!)
            model = nil
            for _ in 0..<400 where held != nil { try await Task.sleep(nanoseconds: 5_000_000) }
            XCTAssertNil(held, "after \(pause) ms")
        }
    }

    func testACancelledPartWithThePageStillUpIsLetGoToo() async throws {
        let first = try await take("first")
        let model = try await open(first)
        making(model)
        model.actions.cancelSend()
        try await RoomEditFixtures.settle(model)
        XCTAssertFalse(RoomEditModel.isAtWork(with: first))
        XCTAssertFalse(model.closed)
    }

    func testAPartCutFromWatchIsInTheQuitSentence() async {
        let said = await RoomSendPart.counted { RoomEditModel.quitLoses }
        XCTAssertEqual(said, RoomAskFirst.workLost(adding: false, making: true))
        XCTAssertNil(RoomEditModel.quitLoses)
    }

    func testDeleteNamesWhatUsesTheRecording() async throws {
        let first = try await take("first"), second = try await take("second"), third = try await take("third")
        let model = try await open(first)
        adding(second, to: model)
        try await RoomEditFixtures.settle(model)
        XCTAssertTrue(RoomJoined.uses(first, second))
        XCTAssertFalse(RoomJoined.uses(second, first))
        XCTAssertFalse(RoomJoined.uses(third, second))
        // Why it is said: with the other one gone, this one cannot be saved or sent.
        try FileManager.default.removeItem(at: second)
        XCTAssertNotNil(RoomJoined.why(first))
        func text(_ names: [String]) -> String {
            RoomSessions.deleteQuestion(name: "Made up", when: "Today", removal: .files([]), usedBy: names).text
        }
        XCTAssertTrue(text(["Friday intro"]).contains("\u{201C}Friday intro\u{201D} uses it and will lose that part."))
        XCTAssertTrue(text(["One", "Two"]).contains("2 other recordings use it and will lose that part."))
        XCTAssertFalse(text([]).contains("uses it"))
    }

    func testQuitAndDeleteSayItInTheirOneQuestion() {
        XCTAssertNil(RoomAskFirst.workLost(adding: false, making: false))
        let work = "The recording you\u{2019}re adding won\u{2019}t be added."
        XCTAssertEqual(RoomAskFirst.workLost(adding: true, making: false), work)
        let quit = RoomAskFirst.quitLosing(work: work, unsaved: true)
        XCTAssertEqual(quit.text, "\(work) \(RoomAskFirst.unsavedLost)")
        XCTAssertEqual(quit.title, "Quit Greenroom?")
        XCTAssertEqual(RoomAskFirst.quitLosing(work: nil, unsaved: true), RoomAskFirst.discardOnQuit)
        let room = RoomSessionRules.quitQuestion(recording: false, disconnects: ["Maya"], uploading: false, work: work)
        XCTAssertTrue(room.text.hasSuffix(work), room.text)
        let delete = RoomSessions.deleteQuestion(name: "Made up", when: "Today", removal: .files([]), editorWork: true)
        XCTAssertTrue(delete.text.contains("Anything the editor is still making with it stops."), delete.text)
    }
}
