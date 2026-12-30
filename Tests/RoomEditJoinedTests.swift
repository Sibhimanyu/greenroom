import AVFoundation
import XCTest

/// "Another recording" comes with its own edit (26 Dec): what was removed or hidden there stays so here. Made-up
/// recordings in a temporary folder; no window.
@MainActor final class RoomEditJoinedTests: XCTestCase {
    private var folder: URL!
    private var models: [RoomEditModel] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditJoinedTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        RoomShareEditedOnly.roomsOn = true
    }

    override func tearDown() async throws {
        for model in models {
            model.close()
            try await RoomEditFixtures.settle(model)
        }
        models = []
        try? FileManager.default.removeItem(at: folder)
    }

    private func take(_ name: String, seconds: Double = 4, on: [ClosedRange<Double>] = []) async throws -> URL {
        let clip = folder.appendingPathComponent("\(name)-source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: seconds, on: on)
        return try RoomEditFixtures.take(from: clip, in: folder.appendingPathComponent(name))
    }

    private func open(_ take: URL) async throws -> RoomEditModel {
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { _, _, _ in })
        models.append(model)
        try await RoomEditFixtures.settle(model)
        return model
    }

    private func sent(_ take: URL) -> [String]? {
        RoomShareEditedOnly.videos(in: take.deletingLastPathComponent())?.map(\.lastPathComponent)
    }

    private func add(_ other: URL, to model: RoomEditModel) async throws {
        model.chooseFile = { _, _ in other }
        model.actions.addRecording()
        try await RoomEditFixtures.settle(model)
    }

    private func edit(_ take: URL, remove from: Double, _ to: Double) {
        var doc = RoomEditRender.rooms(for: take)
        doc.apply { $0.changes.append(RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: from, end: to)])) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
    }

    private func seconds(_ file: URL) async throws -> Double { try await AVURLAsset(url: file).load(.duration).seconds }

    /// The seconds at which the picture is white, and at which the tone sounds (to a tenth).
    private func lit(_ file: URL) async throws -> (picture: Set<Int>, sound: Set<Int>) {
        let asset = AVURLAsset(url: file)
        var picture: Set<Int> = [], sound: Set<Int> = []
        let video = try await asset.loadTracks(withMediaType: .video)
        let pictures = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderTrackOutput(track: try XCTUnwrap(video.first), outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        pictures.add(frames)
        XCTAssertTrue(pictures.startReading())
        while let sample = frames.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let value = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)[1]
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            if value > 128 { picture.insert(Int(CMSampleBufferGetPresentationTimeStamp(sample).seconds * 10 + 0.5)) }
        }
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let sounds = try AVAssetReader(asset: asset)
        let samples = AVAssetReaderTrackOutput(track: try XCTUnwrap(audio.first), outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false])
        sounds.add(samples)
        XCTAssertTrue(sounds.startReading())
        var count = 0
        while let sample = samples.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            var floats = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            floats.withUnsafeMutableBytes { bytes in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
            }
            for value in floats {
                if abs(value) > 0.2 { sound.insert(count / 4_800) }
                count += 1
            }
        }
        return (picture, sound)
    }

    private func export(_ take: URL) async throws -> URL {
        let out = folder.appendingPathComponent("out-\(UUID().uuidString).mp4")
        try await RoomEditRender.export(take: take, to: out)
        return out
    }

    private func held(_ take: URL, _ words: String, line: UInt = #line) async {
        XCTAssertTrue(RoomEditRender.refusal(for: take)?.contains(words) == true,
                      "\(RoomEditRender.refusal(for: take) ?? "not held")", line: line)
        do {
            _ = try await export(take)
            XCTFail("made all the same", line: line)
        } catch {}
    }

    func testWhatWasRemovedThereStaysOut() async throws {
        let take = try await take("one")
        // White and sounding from 0.5 to 1 (removed there) and from 2.5 to 3 (kept).
        let other = try await self.take("two", on: [0.5...1, 2.5...3])
        edit(other, remove: 0.2, 1.4)
        let bytes = try Data(contentsOf: other)
        let model = try await open(take)
        try await add(other, to: model)
        XCTAssertNil(model.state.problem)
        XCTAssertEqual(model.state.kept, 4 + 2.8, accuracy: 0.1)
        let out = try await export(take)
        let length = try await seconds(out)
        XCTAssertEqual(length, 4 + 2.8, accuracy: 0.1)
        let lit = try await lit(out)
        // 2.5 to 3 there is 1.3 to 1.8 of what is left of it, after the four seconds here.
        XCTAssertFalse(lit.picture.isEmpty)
        XCTAssertTrue(lit.picture.allSatisfy { (52...59).contains($0) }, "\(lit.picture.sorted())")
        XCTAssertTrue(lit.sound.allSatisfy { (52...59).contains($0) }, "\(lit.sound.sorted())")
        XCTAssertFalse(lit.sound.isEmpty)
        XCTAssertEqual(try Data(contentsOf: other), bytes, "the recording added is only read")
        XCTAssertTrue(model.state.canSendPart)
    }

    func testAnEditThatCannotBeReadIsNotAddedAndIsSaid() async throws {
        let take = try await take("one")
        let other = try await self.take("two")
        try Data(#"{"version":99}"#.utf8).write(to: RoomEditStore.url(for: other))
        let model = try await open(take)
        try await add(other, to: model)
        XCTAssertTrue(model.document.changes.isEmpty)
        XCTAssertEqual(model.state.problem, "\u{201C}A recording\u{201D} was not added: its edits can\u{2019}t be read.")
    }

    func testARecordingEditedAfterItWasAddedHoldsThisOne() async throws {
        let take = try await take("one")
        let edited = try await self.take("two")
        let plain = try await self.take("three")
        edit(edited, remove: 1, 2)
        for other in [edited, plain] {
            let model = try await open(take)
            try await add(other, to: model)
            XCTAssertNil(RoomEditRender.refusal(for: take))
            let copy = RoomSender.editedFile(of: take)
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("made".utf8).write(to: copy)
            XCTAssertEqual(sent(take), [copy.lastPathComponent])
            RoomShareEditedOnly.noteCloudIsEditedOnly(take.deletingLastPathComponent())
            edit(other, remove: 3, 3.5)
            await held(take, "was edited after it was added")
            XCTAssertEqual(sent(take), [], "nothing is sent")
            XCTAssertTrue(RoomShareEditedOnly.isOutdated(take))
            let again = try await open(take)
            XCTAssertFalse(again.state.canSendPart)
            XCTAssertEqual(again.state.problem, RoomEditRender.refusal(for: take))
            again.actions.takeBack(try XCTUnwrap(again.state.changes.last?.id))
            XCTAssertNil(again.state.problem)
            XCTAssertTrue(again.state.canSendPart)
            try await add(other, to: again)
            XCTAssertNil(RoomEditRender.refusal(for: take), "added again, with its edit of now")
            again.actions.takeBack(try XCTUnwrap(again.state.changes.last?.id))
            try FileManager.default.removeItem(at: copy.deletingLastPathComponent())
        }
    }

    /// Added before today: the file as it was recorded went in.
    func testAJoinFromBeforeHoldsOnlyWhenThatRecordingHasAnEdit() async throws {
        let take = try await take("one")
        let other = try await self.take("two")
        var doc = RoomEditDocument()
        doc.apply { $0.changes.append(RoomEditChange(kind: .join, path: other.path, name: "Two", duration: 4)) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        XCTAssertNil(RoomEditRender.refusal(for: take))
        let before = try await seconds(try await export(take))
        XCTAssertEqual(before, 8, accuracy: 0.1)
        edit(other, remove: 1, 2)
        await held(take, "\u{201C}Two\u{201D} has edits of its own that are not in this video")
        let model = try await open(take)
        XCTAssertEqual(model.state.changes.count, 1, "nothing is taken away")
        XCTAssertEqual(model.state.kept, 8, accuracy: 0.1)
    }

    /// The old editor's own "add a recording" never took that recording's edit either.
    func testAnOldEditorsJoinHoldsWhenThatRecordingHasAnEdit() async throws {
        let take = try await take("one")
        let other = try await self.take("two")
        var old = TakeEditDocument()
        old.joins = [.init(id: UUID(), path: other.path, trimStart: 0, trimEnd: 4, duration: 4)]
        XCTAssertTrue(TakeFolder.saveEdit(old, for: take))
        XCTAssertNil(RoomEditRender.refusal(for: take))
        edit(other, remove: 1, 2)
        await held(take, "Take back the changes made in the old editor")
    }

    func testNoRecordingIsJoinedInACircle() async throws {
        let take = try await take("one")
        let other = try await self.take("two")
        let second = try await open(other)
        try await add(take, to: second)
        XCTAssertEqual(second.document.changes.count, 1)
        let first = try await open(take)
        try await add(other, to: first)
        XCTAssertTrue(first.document.changes.isEmpty)
        XCTAssertEqual(first.state.problem, "\u{201C}A recording\u{201D} was not added: this recording is already in it.")
    }

    /// A recording with a recording in it: a change to the innermost holds the outermost.
    func testAChangeTwoDeepIsSeen() async throws {
        let take = try await take("one")
        let middle = try await self.take("two")
        let inner = try await self.take("three")
        let second = try await open(middle)
        try await add(inner, to: second)
        let first = try await open(take)
        try await add(middle, to: first)
        XCTAssertNil(RoomEditRender.refusal(for: take))
        let length = try await seconds(try await export(take))
        XCTAssertEqual(length, 12, accuracy: 0.15)
        edit(inner, remove: 1, 2)
        await held(take, "was edited after it was added")
    }

    func testDeletingTheRecordingTakesWhatWasMadeForIt() async throws {
        let take = try await take("one")
        let other = try await self.take("two")
        edit(other, remove: 1, 2)
        let model = try await open(take)
        try await add(other, to: model)
        let made = try XCTUnwrap(model.document.changes.first?.path)
        XCTAssertNotEqual(made, other.path)
        XCTAssertTrue(made.hasPrefix(take.deletingLastPathComponent().path + "/."), "hidden, so no folder share takes it")
        let second = take.deletingLastPathComponent().appendingPathComponent("Take 2.mp4")
        try FileManager.default.copyItem(at: take, to: second)
        guard case .files(let going) = RoomSessions.removal(of: take, others: [second], clipExports: { _ in [] })
        else { return XCTFail("the folder has another recording") }
        XCTAssertTrue(going.contains { made.hasPrefix($0.path + "/") }, "\(going)")
    }
}
