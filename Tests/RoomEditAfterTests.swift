import AVFoundation
import XCTest

/// After the recording (night 3, round 5): keys under a card, sending a part, words that fail or outlive their page,
/// and leaving while a recording is being added. Made-up recordings in a temporary folder; no window.
@MainActor final class RoomEditAfterTests: XCTestCase {
    private var folder: URL!
    private var models: [RoomEditModel] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditAfterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for model in models {
            model.close()
            try await RoomEditFixtures.settle(model)
        }
        models = []
        RoomAskingNow.up = 0
        try? FileManager.default.removeItem(at: folder)
    }

    private func take(_ name: String = "one", words: [RoomEditWord] = []) async throws -> URL {
        let clip = folder.appendingPathComponent("\(name)-source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: 6, on: [0...6])
        return try RoomEditFixtures.take(from: clip, in: folder.appendingPathComponent(name), words: words)
    }

    private func open(_ take: URL, done: @escaping () -> Void = {},
                      sendPart: @escaping (URL, ClosedRange<Double>, String) -> Void = { url, _, _ in
                          try? FileManager.default.removeItem(at: url)
                      }, ready: Bool = true) async throws -> RoomEditModel {
        let model = RoomEditModel(take: take, name: "Made up", done: done, sendPart: sendPart)
        models.append(model)
        if ready { try await RoomEditFixtures.settle(model) }
        return model
    }

    private func wait(_ what: String, _ until: () -> Bool) async throws {
        let started = Date()
        while !until() {
            guard Date().timeIntervalSince(started) < 10 else { return XCTFail("never: \(what)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: Keys

    func testNoKeyReachesTheEditorUnderACardOrAQuestion() {
        XCTAssertTrue(RoomEditRules.takesKeys(asking: 0, menuOpen: false, modal: false))
        XCTAssertFalse(RoomEditRules.takesKeys(asking: 1, menuOpen: false, modal: false))
        XCTAssertFalse(RoomEditRules.takesKeys(asking: 0, menuOpen: true, modal: false))
        XCTAssertFalse(RoomEditRules.takesKeys(asking: 0, menuOpen: false, modal: true))
    }

    // MARK: Send this part

    func testTheSheetStaysUntilThePartIsMadeAndThePickIsLetGo() async throws {
        var sent: [(URL, ClosedRange<Double>)] = []
        let model = try await open(try await take(), sendPart: { url, range, _ in sent.append((url, range)) })
        model.actions.pick(1...3)
        model.actions.openSendPart()
        model.actions.sendLink()
        XCTAssertNotNil(model.state.sendPart?.busy)
        XCTAssertTrue(sent.isEmpty)
        // Return in the name field asks again: one part, not two.
        model.actions.sendLink()
        try await RoomEditFixtures.settle(model)
        XCTAssertEqual(sent.count, 1)
        XCTAssertNil(model.state.sendPart)
        XCTAssertNil(model.state.picked, "Delete would otherwise remove what is being sent")
        sent.forEach { try? FileManager.default.removeItem(at: $0.0) }
    }

    func testLeavingTheSheetStopsThePart() async throws {
        var sent = 0
        let model = try await open(try await take(), sendPart: { _, _, _ in sent += 1 })
        model.actions.pick(1...3)
        model.actions.openSendPart()
        model.actions.sendLink()
        model.actions.cancelSend()
        try await RoomEditFixtures.settle(model)
        XCTAssertEqual(sent, 0)
        XCTAssertNil(model.state.sendPart)
    }

    func testSavingACopyOfAPartSaysCopySaved() async throws {
        let model = try await open(try await take())
        var said: [String] = []
        let out = folder.appendingPathComponent("part.mp4")
        model.saidSaved = { said.append($0) }
        model.chooseSave = { _ in out }
        model.actions.pick(1...3)
        model.actions.openSendPart()
        model.actions.sendFile()
        try await RoomEditFixtures.settle(model)
        XCTAssertEqual(said, ["part.mp4"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
    }

    /// The editor's render is the part already: it is moved into the new recording, not encoded again.
    func testAMadePartIsNotEncodedASecondTime() async throws {
        let made = folder.appendingPathComponent("made.mp4")
        try await RoomEditFixtures.clip(made, seconds: 3, on: [0...3])
        let bytes = try Data(contentsOf: made)
        var cuts = 0
        let file = try await RoomSendPart.make(from: made, range: 0...3, name: "Part", in: folder.appendingPathComponent("parts"),
                                               removingSource: true, cut: { _, _, _ in cuts += 1 })
        XCTAssertEqual(cuts, 0)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: made.path))
    }

    // MARK: Words

    /// Stands in for the transcriber: it answers when told to.
    private final class Ears {
        var calls = 0
        var fails = false
        var held = false
        func listen() async throws -> [ScreenroomSpokenWord] {
            calls += 1
            while held { try await Task.sleep(nanoseconds: 10_000_000) }
            if fails { throw CocoaError(.fileReadCorruptFile) }
            return [ScreenroomSpokenWord(text: "Hello.", atMs: 1000, durationMs: 500)]
        }
    }

    private func hearing(_ take: URL, _ ears: Ears) async throws -> RoomEditModel {
        // The fixture's words are taken away, so that there is something to write.
        try? FileManager.default.removeItem(at: TakeFiles.url(.roomsWords, for: take))
        let model = try await open(take, ready: false)
        var settings = ScreenroomTranscriberSettings()
        settings.engine = .whisper
        model.listenWith = settings
        model.listen = { _, _, _, _ in try await ears.listen() }
        return model
    }

    func testWordsThatFailedCanBeTriedAgain() async throws {
        let ears = Ears()
        ears.fails = true
        let model = try await hearing(try await take(), ears)
        try await RoomEditFixtures.settle(model)
        guard case .failed = model.state.wordsState else { return XCTFail("\(model.state.wordsState)") }
        ears.fails = false
        model.actions.writeWords()
        try await RoomEditFixtures.settle(model)
        XCTAssertEqual(model.state.wordsState, .ready)
        XCTAssertEqual(model.state.words.map(\.text), ["Hello."])
    }

    func testWordsCarryOnAfterThePageClosesAndOpeningItAgainWaitsForThem() async throws {
        let ears = Ears()
        ears.held = true
        let take = try await take()
        let first = try await hearing(take, ears)
        try await wait("writing") { ears.calls == 1 }
        first.close()
        try await RoomEditFixtures.settle(first)
        XCTAssertNotNil(RoomEditWordsJob.on(take), "still being written")

        let second = try await hearing(take, ears)
        try await wait("the same progress") { second.state.wordsState == .writing }
        ears.held = false
        try await RoomEditFixtures.settle(second)
        XCTAssertEqual(ears.calls, 1, "one run for a recording")
        XCTAssertEqual(second.state.words.map(\.text), ["Hello."])
        XCTAssertNotNil(RoomEditWordsFile.read(for: take), "kept beside the recording")
        XCTAssertNil(RoomEditWordsJob.on(take))
    }

    func testDeletingTheRecordingStopsItsWords() async throws {
        let ears = Ears()
        ears.held = true
        let take = try await take()
        try FileManager.default.removeItem(at: TakeFiles.url(.roomsWords, for: take))
        var settings = ScreenroomTranscriberSettings()
        settings.engine = .whisper
        let job = RoomEditWordsJob.start(take: take, files: [take], settings: settings, voices: [], every: 0.05,
                                         listen: { _, _, _, _ in try await ears.listen() })
        try await wait("writing") { ears.calls == 1 }
        try FileManager.default.removeItem(at: take)
        let outcome = await job.finished()
        XCTAssertEqual(outcome?.stopped, true)
        XCTAssertNil(RoomEditWordsJob.on(take))
        XCTAssertNil(RoomEditWordsFile.read(for: take), "nothing is written for a recording that is gone")
    }

    // MARK: Leaving while a recording is added

    func testLeavingWhileARecordingIsAddedAsksOnce() async throws {
        let other = folder.appendingPathComponent("other.mp4")
        try await RoomEditFixtures.clip(other, seconds: 3, on: [0...3])
        RoomEditWordsFile(words: [], verbatim: true).save(for: other)
        var left = 0
        let model = try await open(try await take(words: [RoomEditWord(text: "Hi.", start: 1, end: 1.4)]), done: { left += 1 })
        model.chooseFile = { _, _ in other }
        model.actions.addRecording()
        model.actions.done()
        XCTAssertTrue(model.state.asksStopAdding)
        model.actions.done()
        XCTAssertEqual(left, 0)
        model.actions.stopAdding(false)
        XCTAssertFalse(model.state.asksStopAdding)
        XCTAssertEqual(left, 0)
        model.actions.done()
        model.actions.stopAdding(true)
        XCTAssertEqual(left, 1)
        try await RoomEditFixtures.settle(model)
        XCTAssertTrue(model.document.changes.isEmpty, "nothing was added")
    }

    func testNothingIsAskedOnceItHasBeenAdded() async throws {
        let other = folder.appendingPathComponent("other.mp4")
        try await RoomEditFixtures.clip(other, seconds: 3, on: [0...3])
        RoomEditWordsFile(words: [], verbatim: true).save(for: other)
        var left = 0
        let model = try await open(try await take(), done: { left += 1 })
        model.chooseFile = { _, _ in other }
        model.actions.addRecording()
        try await RoomEditFixtures.settle(model)
        model.actions.done()
        XCTAssertFalse(model.state.asksStopAdding)
        XCTAssertEqual(left, 1)
    }
}
