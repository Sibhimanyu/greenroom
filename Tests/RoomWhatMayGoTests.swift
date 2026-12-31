import AVFoundation
import XCTest

/// What was cut or hidden never reaches anyone (plans/rooms/reports/n2-R1.md: F5, F7a, F8, F4, and chat sent during
/// a removed stretch). Made-up recordings in a temporary folder; nothing is sent.
@MainActor final class RoomWhatMayGoTests: XCTestCase {
    private var folder: URL!
    private var roomsWereOn = false

    override func setUp() async throws {
        roomsWereOn = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = true
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomWhatMayGoTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        RoomShareEditedOnly.roomsOn = roomsWereOn
        try? FileManager.default.removeItem(at: folder)
    }

    private var take: URL { folder.appendingPathComponent("talk.mp4") }

    private func write(_ text: String, _ path: String) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func removal(_ range: ClosedRange<Double>, source: UUID? = nil) -> RoomEditChange {
        RoomEditChange(kind: .remove, spans: [RoomEditSpan(source: source, start: range.lowerBound, end: range.upperBound)])
    }

    @discardableResult private func save(_ changes: [RoomEditChange], for take: URL) -> RoomEditDocument {
        var doc = RoomEditDocument()
        doc.apply { $0.changes = changes }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        return doc
    }

    private func oldEdit(_ change: (inout TakeEditDocument) -> Void) throws {
        var old = TakeEditDocument()
        change(&old)
        XCTAssertTrue(TakeFolder.updateEdit(for: take) { $0 = old })
    }

    private func edited() throws { try write("cut", "shared edit/talk edited.mp4") }

    // MARK: F5, several recordings in one folder

    func testAFolderWithAnEditedRecordingAmongSeveralIsHeld() throws {
        try write("all of it", "talk.mp4")
        try write("another", "second.mp4")
        XCTAssertNil(RoomShareEditedOnly.hold(in: folder), "no edit: the folder goes as it always has")
        save([removal(1...2)], for: take)
        XCTAssertEqual(RoomShareEditedOnly.hold(in: folder), RoomShareEditedOnly.severalLine)
        XCTAssertEqual(ShareScanner.scan(folder: folder, options: ShareOptions()).held, RoomShareEditedOnly.severalLine)
        XCTAssertFalse(RoomShareEditedOnly.cloudIsEditedOnly(folder))
        // Taken back: the folder goes again.
        save([], for: take)
        XCTAssertNil(RoomShareEditedOnly.hold(in: folder))
    }

    func testSeveralRecordingsWithAnUnreadableOrOldEditAreHeld() throws {
        try write("all of it", "talk.mp4")
        try write("another", "second.mp4")
        try write(#"{"version":99}"#, "talk.rooms-edit.json")
        XCTAssertEqual(RoomShareEditedOnly.hold(in: folder), RoomShareEditedOnly.severalLine)
        try FileManager.default.removeItem(at: RoomEditStore.url(for: take))
        try oldEdit { $0.cuts = [.init(id: UUID(), start: 1, end: 2)] }
        XCTAssertEqual(RoomShareEditedOnly.hold(in: folder), RoomShareEditedOnly.severalLine)
        RoomShareEditedOnly.roomsOn = false
        XCTAssertNil(RoomShareEditedOnly.hold(in: folder))
    }

    // MARK: F7a, the old editor's edit with no edited video yet

    func testAnOldCutOrBlurWithNoEditedVideoSendsNothing() throws {
        let edits: [(String, (inout TakeEditDocument) -> Void)] = [
            ("cut", { $0.cuts = [.init(id: UUID(), start: 1, end: 2)] }),
            ("trim", { $0.trimStart = 1 }),
            ("blur", { $0.annotations = [.init(id: UUID(), kind: "blur", rect: NormRect(x: 0, y: 0, width: 1, height: 1),
                                               start: 0, end: 1, text: "", color: "")] }),
            ("chat", { $0.removals.hiddenChatIDs = ["m1"] }),
        ]
        for (name, edit) in edits {
            try? FileManager.default.removeItem(at: folder)
            try write("all of it", "talk.mp4")
            try oldEdit(edit)
            XCTAssertEqual(RoomShareEditedOnly.videos(in: folder), [], name)
            let scan = ShareScanner.scan(folder: folder, options: ShareOptions())
            XCTAssertEqual(scan.files.map(\.path), [], name)
            try edited()
            XCTAssertEqual(RoomShareEditedOnly.videos(in: folder)?.map(\.lastPathComponent), ["talk edited.mp4"], name)
        }
    }

    func testAnOldEditThatOnlyAddsSomethingChangesNothing() throws {
        try write("all of it", "talk.mp4")
        try oldEdit { $0.speed = [.init(id: UUID(), start: 1, end: 2, factor: 2)] }
        XCTAssertNil(RoomShareEditedOnly.videos(in: folder))
    }

    func testWithRoomsOffAnOldCutGoesAsBefore() throws {
        try write("all of it", "talk.mp4")
        try oldEdit { $0.cuts = [.init(id: UUID(), start: 1, end: 2)] }
        RoomShareEditedOnly.roomsOn = false
        XCTAssertNil(RoomShareEditedOnly.videos(in: folder))
        XCTAssertTrue(ShareScanner.scan(folder: folder, options: ShareOptions()).files.map(\.path).contains("talk.mp4"))
    }

    // MARK: F8, a rooms edit of no bytes

    func testARoomsEditOfNoBytesIsUnreadableAndNothingGoes() throws {
        try write("all of it", "talk.mp4")
        XCTAssertEqual(RoomEditStore.read(for: take), .missing)
        try write("", "talk.rooms-edit.json")
        XCTAssertEqual(RoomEditStore.read(for: take), .unreadable, "not the .missing that was read before")
        XCTAssertNotNil(RoomEditStore.refusal(for: take))
        XCTAssertEqual(RoomShareEditedOnly.hold(in: folder), RoomShareEditedOnly.unreadableLine)
        XCTAssertFalse(RoomEditStore.save(RoomEditDocument(), for: take), "never written over")
        XCTAssertTrue(RoomOldEdit.startAgain(take), "and there is a way out")
        XCTAssertNil(RoomShareEditedOnly.hold(in: folder))
    }

    // MARK: F4, a change made elsewhere

    private func editor() async throws -> (RoomEditModel, URL) {
        let clip = folder.appendingPathComponent("source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: 4, on: [0.5...3.5])
        let take = try RoomEditFixtures.take(from: clip, in: folder.appendingPathComponent("one"))
        let model = RoomEditModel(take: take, name: "Talk", done: {}, sendPart: { _, _, _ in })
        try await RoomEditFixtures.settle(model)
        return (model, take)
    }

    func testAChangeMadeElsewhereIsNotWrittenOverAndItIsSaid() async throws {
        let (model, take) = try await editor()
        defer { model.close() }
        let other = save([removal(0.5...1)], for: take)
        model.actions.pick(2...2.5)
        model.actions.remove()
        XCTAssertEqual(RoomEditStore.read(for: take), .readable(other), "the other change stays")
        XCTAssertEqual(model.document, other, "and is what is shown")
        XCTAssertEqual(model.state.problem, RoomEditModel.changedElsewhereLine)
        XCTAssertEqual(model.state.changes.count, 1)
        // Made again, it is added to what is there.
        model.actions.pick(2...2.5)
        model.actions.remove()
        XCTAssertNil(model.state.problem)
        XCTAssertEqual(model.document.changes.count, 2)
        try await RoomEditFixtures.settle(model)
    }

    func testAnEditRemovedOrDamagedElsewhereIsNotWrittenOver() async throws {
        let (model, take) = try await editor()
        defer { model.close() }
        model.actions.pick(0.5...1)
        model.actions.remove()
        try FileManager.default.removeItem(at: RoomEditStore.url(for: take))
        model.actions.undo()
        XCTAssertEqual(model.state.problem, RoomEditModel.changedElsewhereLine)
        XCTAssertEqual(RoomEditStore.read(for: take), .missing)
        XCTAssertEqual(model.document, RoomEditDocument())
        try Data(#"{"version":99}"#.utf8).write(to: RoomEditStore.url(for: take))
        model.actions.pick(2...2.5)
        model.actions.remove()
        XCTAssertEqual(try Data(contentsOf: RoomEditStore.url(for: take)), Data(#"{"version":99}"#.utf8))
        XCTAssertNotEqual(model.state.problem, RoomEditModel.changedElsewhereLine)
        XCTAssertNotNil(model.state.problem)
        XCTAssertFalse(model.state.canSendPart)
        try await RoomEditFixtures.settle(model)
    }

    // MARK: Chat and reactions sent during a removed stretch

    /// A black recording of 4 s whose chat box was on, with one thing said at `at`.
    private func talk(_ name: String, chatAt: Double? = nil, reactionAt: Double? = nil) async throws -> URL {
        let clip = folder.appendingPathComponent("\(name)-source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: 4, on: [])
        let take = try RoomEditFixtures.take(from: clip, in: folder.appendingPathComponent(name))
        let layout = ProgramLayoutSnapshot(shot: "Stage", cameraShape: "rectangle", chatOn: true, reactionsOn: true)
        var entries = [ProgramLayoutEntry(t: 0, layout: layout)]
        if let chatAt {
            entries.append(ProgramLayoutEntry(t: chatAt, chatShown: "m1", sender: "Sample", text: "THE SECRET THE SECRET THE SECRET"))
        }
        if let reactionAt {
            entries.append(ProgramLayoutEntry(t: reactionAt, sender: "Sample", reaction: "r1", glyph: "\u{1F44D}"))
        }
        ProgramLayoutStore.finish(ProgramLayoutTimeline(overlaysBurnedIn: false, entries: entries), for: take)
        return take
    }

    /// The times of the frames of `file` with something drawn on the black.
    private func drawn(_ file: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: file)
        let track = try await asset.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(track.first), outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRow(buffer)
            var lit = false
            for y in 0..<CVPixelBufferGetHeight(buffer) {
                for x in 0..<CVPixelBufferGetWidth(buffer) where bytes[y * row + x * 4 + 1] > 60 { lit = true }
            }
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            if lit { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
        }
        return times
    }

    private func made(_ take: URL) async throws -> [Double] {
        let out = folder.appendingPathComponent("out-\(UUID().uuidString).mp4")
        try await RoomEditRender.export(take: take, to: out)
        return try await drawn(out)
    }

    func testAChatMessageSentDuringARemovedStretchIsNeverDrawn() async throws {
        let take = try await talk("chat", chatAt: 1.5)
        save([removal(1...2)], for: take)
        let times = try await made(take)
        XCTAssertEqual(times, [], "sent in the part that was taken out")
    }

    func testAChatMessageSentInAKeptStretchIsStillDrawn() async throws {
        let take = try await talk("chat", chatAt: 2.5)
        save([removal(1...2)], for: take)
        let times = try await made(take)
        XCTAssertFalse(times.isEmpty, "the control: chat that was kept shows")
    }

    func testAReactionSentDuringARemovedStretchIsNeverDrawn() async throws {
        let take = try await talk("reaction", reactionAt: 1.8)
        save([removal(1...2)], for: take)
        let times = try await made(take)
        XCTAssertEqual(times, [])
    }

    func testChatRemovedInsideAJoinedRecordingIsNeverDrawn() async throws {
        let first = try await talk("first")
        let second = try await talk("second", chatAt: 1.5)
        let join = RoomEditChange(kind: .join, path: second.path, duration: 4)
        save([join, removal(1...2, source: join.id)], for: first)
        let times = try await made(first)
        XCTAssertEqual(times, [])
    }

    func testAPartLeavesOutChatSentOutsideIt() async throws {
        let take = try await talk("part", chatAt: 0.5)
        let recipe = try await RoomEditRender.partRecipe(take: take, range: 2...4, words: [], tall: false)
        let out = folder.appendingPathComponent("part.mp4")
        try await RoomEditRender.export(recipe: recipe, take: take, to: out)
        let times = try await drawn(out)
        XCTAssertEqual(times, [])
    }
}
