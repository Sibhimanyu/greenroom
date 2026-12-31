//
//  FinishedVideoExportTests.swift
//  GreenroomTests
//
//  The real export on a small SYNTHETIC take (generated colour frames and a made-up chat log in a temp folder, never a real
//  recording): `FinishedVideo` draws the chat back in for a file, a cut, an upload copy, a cropped edit and a joined take, and
//  leaves an older take and a quiet stretch as recorded.
//
//  Spec: studio-recording R63.6
//

import AVFoundation
import CoreImage
import XCTest

final class FinishedVideoExportTests: XCTestCase {
    private var directory: URL!
    private let size = CGSize(width: 640, height: 360)
    private let base: (r: Int, g: Int, b: Int) = (20, 40, 90)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FinishedVideoExportTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    // MARK: Synthetic take

    private func makeTake(_ name: String, seconds: Double = 4, chatAt: Double? = nil) async throws -> URL {
        let url = directory.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<Int(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixels = buffer!
            CVPixelBufferLockBaseAddress(pixels, [])
            let data = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixels)
            for y in 0..<Int(size.height) {
                for x in 0..<Int(size.width) {
                    let p = data + y * stride + x * 4
                    p[0] = UInt8(base.b); p[1] = UInt8(base.g); p[2] = UInt8(base.r); p[3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        if let chatAt { writeChat(for: url, at: chatAt) }
        return url
    }

    /// The layout timeline the program writes: the style (chat on), then one message shown.
    private func writeChat(for take: URL, at t: Double, burnedIn: Bool = false) {
        let layout = ProgramLayoutSnapshot(shot: "My stage", cameraShape: "rounded", chatOn: true, reactionsOn: true,
                                           chatRegion: nil, reactionsRegion: nil)
        let timeline = ProgramLayoutTimeline(overlaysBurnedIn: burnedIn, entries: [
            ProgramLayoutEntry(t: 0, layout: layout),
            ProgramLayoutEntry(t: t, chatShown: "m1", sender: "Priya", text: "Can you go back one slide?"),
        ])
        ProgramLayoutStore.finish(timeline, for: take)
    }

    // MARK: Looking at a frame

    private struct Frame { let width: Int; let height: Int; let pixels: [UInt8]
        /// The pixels that are not the plain background, and the box around them (top-left origin).
        func changed(from base: (r: Int, g: Int, b: Int)) -> (count: Int, box: CGRect?) {
            var count = 0, minX = width, minY = height, maxX = -1, maxY = -1
            for y in 0..<height { for x in 0..<width {
                let i = (y * width + x) * 4
                let d = abs(Int(pixels[i]) - base.r) + abs(Int(pixels[i + 1]) - base.g) + abs(Int(pixels[i + 2]) - base.b)
                if d > 60 { count += 1; minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
            } }
            return (count, maxX < 0 ? nil : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        }
    }

    private func frame(of url: URL, at seconds: Double) async throws -> Frame {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Frame(width: w, height: h, pixels: pixels)
    }

    private func duration(_ url: URL) async throws -> Double { try await AVURLAsset(url: url).load(.duration).seconds }

    // MARK: Tests

    // MARK: A room\u{2019}s reactions (day 28): never in the MP4, drawn by every way out

    /// A 6 s take with the room\u{2019}s recording switch on and one tap at 1 s, up until 3.8 s.
    private func reactedTake() async throws -> URL {
        let take = try await makeTake("Room.mp4", seconds: 6)
        var layout = ProgramLayoutSnapshot(shot: "My stage", cameraShape: "rounded", chatOn: false, reactionsOn: false,
                                           chatRegion: nil, reactionsRegion: nil)
        layout.floats = true
        ProgramLayoutStore.finish(ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [
            ProgramLayoutEntry(t: 0, layout: layout)]), for: take)
        ReactionLogStore.finish([ReactionLogEntry(id: "r1", sender: "", glyph: "\u{1F44F}", time: Date(timeIntervalSince1970: 0),
                                                  positionMs: 1000, source: ReactionLogRules.page)], for: take)
        return take
    }

    private func emoji(_ url: URL, at seconds: Double) async throws -> Int {
        try await frame(of: url, at: seconds).changed(from: base).count
    }

    func testReactionsAreInNoRecordingAndInEveryCopyOfIt() async throws {
        let take = try await reactedTake()
        var seen = try await emoji(take, at: 1.5)
        XCTAssertEqual(seen, 0, "the recording itself has none")
        let needs = await RoomEditRender.needsMaking(take: take)
        let edited = await RoomEditRender.hasEdit(take: take)
        XCTAssertTrue(needs)
        XCTAssertFalse(edited, "a take with reactions is not an edited one")

        let upload = try await FinishedVideo.of(take).finishedFile()
        defer { upload.discard() }
        XCTAssertTrue(upload.isCopy)
        seen = try await emoji(upload.url, at: 0.5)
        XCTAssertEqual(seen, 0, "not before it was tapped")
        seen = try await emoji(upload.url, at: 1.5)
        XCTAssertGreaterThan(seen, 50)
        seen = try await emoji(upload.url, at: 5)
        XCTAssertEqual(seen, 0, "gone")

        let clip = directory.appendingPathComponent("Clip.mp4")
        _ = try await FinishedVideo.of(take).cut(range: 1...3, to: clip)
        seen = try await emoji(clip, at: 0.5)
        XCTAssertGreaterThan(seen, 50, "take 1.5 s, in a clip")

        // Save a copy and Send, saying how far they are.
        let copy = directory.appendingPathComponent("Copy.mp4")
        let said = Said()
        try await RoomEditRender.writeCopy(of: take, to: copy) { said.add($0) }
        XCTAssertFalse(said.values.isEmpty, "progress, as an edited one shows")
        seen = try await emoji(copy, at: 1.5)
        XCTAssertGreaterThan(seen, 50)
    }

    func testTheEditorsSwitchAndATrimAreSeenInTheFile() async throws {
        let take = try await reactedTake()
        var doc = RoomEditDocument()
        doc.apply { $0.changes = [RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: 0, end: 0.5)])] }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        let trimmed = directory.appendingPathComponent("Trimmed.mp4")
        try await RoomEditRender.export(take: take, to: trimmed)
        var seen = try await emoji(trimmed, at: 0.3)
        XCTAssertEqual(seen, 0, "take 0.8 s")
        seen = try await emoji(trimmed, at: 1)
        XCTAssertGreaterThan(seen, 50, "take 1.5 s, half a second earlier in the edit")

        doc.apply { $0.reactions = false }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        let off = directory.appendingPathComponent("Off.mp4")
        try await RoomEditRender.export(take: take, to: off)
        for t in [0.3, 1, 2] {
            seen = try await emoji(off, at: t)
            XCTAssertEqual(seen, 0, "switched off, at \(t) s")
        }

        let choices = await RoomEditRender.reactionChoices(take: take, choice: nil)
        XCTAssertEqual(choices, [RoomEditReaction(emoji: "\u{1F44F}", count: 1, on: true)])
        doc.apply { $0.reactions = nil; $0.reactionsShown = RoomShownReactions(list: []) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        let none = directory.appendingPathComponent("None.mp4")
        try await RoomEditRender.export(take: take, to: none)
        seen = try await emoji(none, at: 1)
        XCTAssertEqual(seen, 0, "the one emoji taken out in \u{201C}Choose which\u{201D}")
    }

    private final class Said: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [Double] = []
        func add(_ value: Double) { lock.lock(); held.append(value); lock.unlock() }
        var values: [Double] { lock.lock(); defer { lock.unlock() }; return held }
    }

    // Spec: workdrive-sharing SV13
    func testAChatBoxIsDrawnIntoTheFinishedRecording() async throws {
        let take = try await makeTake("Box.mp4")
        var layout = ProgramLayoutSnapshot(shot: "Discussion", cameraShape: "rounded", chatOn: false, reactionsOn: false,
                                           chatRegion: LayerRect(x: 1200, y: 100, width: 640, height: 880), reactionsRegion: nil)
        layout.chatPanel = true
        ProgramLayoutStore.finish(ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [
            ProgramLayoutEntry(t: 0, layout: layout),
            ProgramLayoutEntry(t: 1, chatShown: "m1", sender: "Priya", text: "Can you go back one slide?"),
        ]), for: take)

        let finished = try await FinishedVideo.of(take).finishedFile()
        defer { finished.discard() }
        XCTAssertTrue(finished.isCopy)
        let early = try await frame(of: finished.url, at: 0.5)
        let late = try await frame(of: finished.url, at: 3)
        let changed = zip(early.pixels, late.pixels).filter { abs(Int($0) - Int($1)) > 40 }.count
        XCTAssertGreaterThan(changed, 100, "the message appears in the Chat box")
    }

    // Spec: studio-recording R63.6
    func testAnUploadCopyHasTheChatDrawnInAndIsTakenAwayAfterwards() async throws {
        let take = try await makeTake("Take.mp4", chatAt: 0.5)
        let before = try await frame(of: take, at: 2).changed(from: base)
        XCTAssertEqual(before.count, 0, "the recording itself has no chat in it")

        let finished = try await FinishedVideo.of(take).finishedFile()
        XCTAssertTrue(finished.isCopy)
        XCTAssertNotEqual(finished.url, take)
        let early = try await frame(of: finished.url, at: 0.2).changed(from: base)
        let late = try await frame(of: finished.url, at: 2).changed(from: base)
        XCTAssertEqual(early.count, 0, "nothing is on before the message is shown")
        XCTAssertGreaterThan(late.count, 300, "the message is drawn into the picture")
        let seconds = try await duration(finished.url)
        XCTAssertEqual(seconds, 4, accuracy: 0.2)
        finished.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: finished.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.path), "the recording is never touched")
    }

    // Spec: studio-recording R63.6
    func testAnOlderTakeIsSentAsItIs() async throws {
        let older = try await makeTake("Old.mp4")
        let finished = try await FinishedVideo.of(older).finishedFile()
        XCTAssertFalse(finished.isCopy)
        XCTAssertEqual(finished.url, older)

        let burned = try await makeTake("Burned.mp4")
        writeChat(for: burned, at: 0.5, burnedIn: true)
        let same = try await FinishedVideo.of(burned).finishedFile()
        XCTAssertFalse(same.isCopy)
    }

    // Spec: studio-recording R63.4 R63.6
    func testWhatWasRemovedIsLeftOutAndAQuietTakeIsNotRedrawn() async throws {
        let take = try await makeTake("Take.mp4", chatAt: 0.5)
        var removed = TimelineEdits()
        removed.hide(entryID: "chat-m1")
        TakeFolder.saveRemovals(removed, for: take)
        let finished = try await FinishedVideo.of(take).finishedFile()
        XCTAssertFalse(finished.isCopy, "the only message was removed, so there is nothing to draw")
    }

    // Spec: studio-recording R63.6
    func testAClipWithChatInItIsDrawnAndAClipBeforeItIsACopyOfTheBytes() async throws {
        let take = try await makeTake("Take.mp4", seconds: 6, chatAt: 3)
        let video = FinishedVideo.of(take)

        let quiet = directory.appendingPathComponent("Clip quiet.mp4")
        _ = try await video.cut(range: 0.5...2.5, to: quiet)
        let quietFrame = try await frame(of: quiet, at: 1).changed(from: base)
        XCTAssertEqual(quietFrame.count, 0)

        let loud = directory.appendingPathComponent("Clip loud.mp4")
        let length = try await video.cut(range: 2...5, to: loud)
        XCTAssertEqual(length, 3, accuracy: 0.3)
        // The clip starts at take time 2; the message is shown at 3, so it is up in the clip from its second second.
        let early = try await frame(of: loud, at: 0.3).changed(from: base)
        let late = try await frame(of: loud, at: 2).changed(from: base)
        XCTAssertEqual(early.count, 0)
        XCTAssertGreaterThan(late.count, 300)
    }

    // Spec: studio-recording R63.6
    func testAReplayTailLinesItsFramesUpWithTheTakeItWasCutFrom() async throws {
        // A 4 s file that is the last 4 s of a take at 10 s: the message was shown at take time 12, so it is up from 2 s in.
        let take = try await makeTake("Take.mp4", seconds: 4, chatAt: 12)
        let replay = try await makeTake("Replay.mp4", seconds: 4)
        FinishedVideo.noteReplay(replay, of: take, endsAt: 14)
        defer { FinishedVideo.forgetReplay(replay) }
        let clip = directory.appendingPathComponent("Clip replay.mp4")
        _ = try await FinishedVideo.replay(replay).cut(range: 0...4, to: clip)
        let before = try await frame(of: clip, at: 1.0).changed(from: base)
        let after = try await frame(of: clip, at: 3.0).changed(from: base)
        XCTAssertEqual(before.count, 0)
        XCTAssertGreaterThan(after.count, 300)
    }

    // Spec: studio-recording R63.6
    func testACroppedEditKeepsTheOverlayInsideTheCrop() async throws {
        let take = try await makeTake("Take.mp4", chatAt: 0.5)
        // Where the chat sits on the whole picture (what Edit mode draws with no crop).
        let whole = directory.appendingPathComponent("Whole.mp4")
        try await saveEdit(of: [take], crop: nil, to: whole)
        let shown = try await frame(of: whole, at: 2).changed(from: base)
        let box = try XCTUnwrap(shown.box)
        XCTAssertGreaterThan(shown.count, 300)

        // A crop that is the half of the picture holding the chat.
        let leftHalf = box.midX < size.width / 2
        let topHalf = box.midY < size.height / 2
        let crop = CGRect(x: leftHalf ? 0 : 0.5, y: topHalf ? 0 : 0.5, width: 0.5, height: 0.5)
        let cropped = directory.appendingPathComponent("Cropped.mp4")
        try await saveEdit(of: [take], crop: crop, to: cropped)
        let result = try await frame(of: cropped, at: 2)
        XCTAssertEqual(result.width, Int(size.width / 2))
        XCTAssertEqual(result.height, Int(size.height / 2))
        XCTAssertGreaterThan(result.changed(from: base).count, 100, "the chat is in the cropped picture")
        let early = try await frame(of: cropped, at: 0.2).changed(from: base)
        XCTAssertEqual(early.count, 0)
    }

    // Spec: studio-recording R63.6
    func testAJoinedTakeDrawsItsOwnChatAndTheFirstTakeDrawsItsOwn() async throws {
        let first = try await makeTake("First.mp4", seconds: 3)          // no chat
        let second = try await makeTake("Second.mp4", seconds: 3, chatAt: 0.3)
        let joined = directory.appendingPathComponent("Joined.mp4")
        try await saveEdit(of: [first, second], crop: nil, to: joined)
        let inFirst = try await frame(of: joined, at: 1.5).changed(from: base)
        let inSecond = try await frame(of: joined, at: 5).changed(from: base)
        XCTAssertEqual(inFirst.count, 0)
        XCTAssertGreaterThan(inSecond.count, 300)
    }

    /// What Edit mode's Save does for a flat take: the one composition from `FinishedVideo`, written by the one engine.
    private func saveEdit(of takes: [URL], crop: CGRect?, to output: URL) async throws {
        var durations: [Double] = []
        for take in takes { durations.append(try await duration(take)) }
        let pieces = EditComposition.wholeFilePieces(fileDurations: durations)
        let built = try await EditComposition.build(urls: takes, pieces: pieces)
        let overlays = try XCTUnwrap(FinishedVideo.overlays(forEditOf: takes, pieces: pieces, speed: []))
        let geometry = EditComposition.geometry(canvas: try XCTUnwrap(built.infos.first).size, crop: crop)
        let drawn = FinishedVideo.editComposition(for: built.composition, geometry: geometry, infos: built.infos,
                                                  placements: built.placements, overlays: overlays, post: nil)
        try await FastExportEngine.render(asset: built.composition, videoComposition: drawn, audioMix: nil, to: output,
                                          fileType: .mp4, hevc: false, maxHeight: nil, onProgress: { _ in })
    }
}
