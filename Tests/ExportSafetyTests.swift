//
//  ExportSafetyTests.swift
//  GreenroomTests
//
//  Exports are safe and true, on tiny generated videos in a temporary folder (never a real recording): a cancel or a failure
//  leaves no new file and keeps an old one byte for byte, an edit's own files are never written over, a version is not rendered
//  without what it needs, and both ways of building a recipe agree.
//
//  Spec: editor-redesign "Export safety" EX1 to EX9
//

import AVFoundation
import CoreImage
import XCTest

@MainActor
final class ExportSafetyTests: XCTestCase {
    private var directory: URL!
    private let size = CGSize(width: 320, height: 180)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ExportSafetyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    // MARK: Fixtures

    private func makeVideo(_ name: String, seconds: Double = 2) async throws -> URL {
        let url = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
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
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { break }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            _ = try XCTUnwrap(writer.status == .writing ? writer : nil, "the writer stopped: \(String(describing: writer.error))")
            // A buffer of its own, never the writer's pool: that pool once went away under a frame and ended the
            // whole test process (segfault in CVPixelBufferPoolCreatePixelBuffer, 2026-12-24).
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), 60, CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    private func oldFile(_ name: String = "Old.mp4") throws -> (url: URL, data: Data) {
        let url = directory.appendingPathComponent(name)
        let data = Data("an older export that must survive".utf8)
        try data.write(to: url)
        return (url, data)
    }

    /// What is in the folder, so a test can say nothing was left behind.
    private func names() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []) }

    private func recipe(_ take: URL, edit: TakeEditDocument = TakeEditDocument()) async throws -> ExportRecipe {
        try await VersionRender.recipe(take: take, edit: edit)
    }

    private func export(_ recipe: ExportRecipe, to url: URL, timeMap: TimeMap? = nil,
                        onProgress: @escaping (Double) -> Void = { _ in }) async throws {
        try await VideoExporter.export(recipe: recipe, to: url, hevc: false, maxHeight: nil, fileType: .mp4,
                                       timeMap: timeMap, onProgress: onProgress)
    }

    private func assertThrows(_ work: () async throws -> Void, _ check: (Error) -> Void, file: StaticString = #filePath,
                              line: UInt = #line) async {
        do {
            try await work()
            XCTFail("expected a failure", file: file, line: line)
        } catch {
            check(error)
        }
    }

    // MARK: EX2

    func testAFinishedExportReplacesTheOldFileAndWritesItsTimeMap() async throws {
        let take = try await makeVideo("Take.mp4")
        let old = try oldFile()
        let map = try XCTUnwrap(TimeMapRules.identity(length: 2))
        try await export(try await recipe(take), to: old.url, timeMap: map)
        let seconds = try await AVURLAsset(url: old.url).load(.duration).seconds
        XCTAssertEqual(seconds, 2, accuracy: 0.2)
        let sidecar = try Data(contentsOf: TimeMapRules.sidecarURL(forVideo: old.url))
        XCTAssertEqual(TimeMapRules.decode(sidecar), map)
        XCTAssertEqual(names(), ["Take.mp4", "Old.mp4", "Old.timemap.json"])
    }

    func testAFailedExportLeavesTheOldFileByteForByte() async throws {
        let take = try await makeVideo("Take.mp4")
        let old = try oldFile()
        let broken = try await recipe(take)
        try FileManager.default.removeItem(at: take)
        await assertThrows({ try await self.export(broken, to: old.url) }) { _ in }
        XCTAssertEqual(try Data(contentsOf: old.url), old.data)
        XCTAssertEqual(names(), ["Old.mp4"])
    }

    func testAWriterThatFailsPartWayLeavesNothingNew() async throws {
        struct Full: Error {}
        let old = try oldFile()
        await assertThrows({
            try await SafeOutput.write(to: old.url, inputs: []) { temporary in
                try Data("half a video".utf8).write(to: temporary)
                throw Full()
            }
        }) { XCTAssertTrue($0 is Full) }
        XCTAssertEqual(try Data(contentsOf: old.url), old.data)
        XCTAssertEqual(names(), ["Old.mp4"])
    }

    // MARK: EX3

    func testAnEditsOwnFilesAreRefusedUnderAnyName() async throws {
        let take = try await makeVideo("Take.mp4")
        let original = try Data(contentsOf: take)
        let recipe = try await recipe(take)
        let link = directory.appendingPathComponent("Link.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: take)
        var outputs = [take, link]
        let upper = directory.appendingPathComponent("TAKE.MP4")
        if FileManager.default.fileExists(atPath: upper.path) { outputs.append(upper) }   // a volume that ignores letter case
        for output in outputs {
            await assertThrows({ try await self.export(recipe, to: output) }) {
                XCTAssertEqual($0 as? ExportProblem, .outputIsInput)
            }
        }
        XCTAssertEqual(try Data(contentsOf: take), original)

        let layers = TakeFiles.layersFolder(for: take)
        try FileManager.default.createDirectory(at: layers, withIntermediateDirectories: true)
        let layer = layers.appendingPathComponent("screen.mp4")
        try Data("layer".utf8).write(to: layer)
        var edit = TakeEditDocument()
        edit.music = .init(path: directory.appendingPathComponent("Music.m4a").path, volume: 1, start: 0, duration: 1,
                           clipStart: 0, clipEnd: 1, loops: false, fades: false)
        let inputs = ExportRules.inputs(take: take, edit: edit)
        XCTAssertTrue(ExportRules.isInput(layer, of: inputs))
        XCTAssertTrue(ExportRules.isInput(directory.appendingPathComponent("Music.m4a"), of: inputs))
        XCTAssertFalse(ExportRules.isInput(directory.appendingPathComponent("Take-edit.mp4"), of: inputs))
    }

    // MARK: EX4

    func testCancelMidwayThrowsAndLeavesNoFile() async throws {
        let take = try await makeVideo("Take.mp4", seconds: 20)
        let recipe = try await recipe(take)
        for existing in [false, true] {
            let old = existing ? try oldFile() : nil
            let output = old?.url ?? directory.appendingPathComponent("New.mp4")
            var job: Task<Void, Error>?
            var reached = 0.0
            let cancelled = NSLock()
            job = Task {
                try await self.export(recipe, to: output) { fraction in
                    cancelled.lock(); defer { cancelled.unlock() }
                    reached = max(reached, fraction)
                    if fraction > 0.1 { job?.cancel() }
                }
            }
            await assertThrows({ try await job!.value }) { XCTAssertTrue($0 is CancellationError, "\($0)") }
            XCTAssertLessThan(reached, 0.9, "it stopped instead of reading to the end")
            if let old {
                XCTAssertEqual(try Data(contentsOf: old.url), old.data)
            } else {
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            }
        }
        XCTAssertEqual(names(), ["Take.mp4", "Old.mp4"])
    }

    func testAFailedWriteStopsAtOnceAndEndsEveryTrackOnce() {
        let group = DispatchGroup()
        let stop = ExportStop()
        var read = 0, finished = 0
        let queue = DispatchQueue(label: "test.pump")
        let pump = ExportPump<Int>(group: group, stop: stop, ready: { true },
                                   next: { read += 1; return read < 1000 ? read : nil },
                                   append: { $0 < 3 }, finish: { finished += 1 })
        queue.sync { pump.drain() }
        pump.arm(on: queue)
        stop.stop()
        queue.sync { pump.drain() }
        XCTAssertEqual(group.wait(timeout: .now() + 1), .success)
        XCTAssertEqual(read, 3)
        XCTAssertEqual(finished, 1)
    }

    func testAStopEndsATrackThatIsNeverAskedForMore() {
        let group = DispatchGroup()
        let stop = ExportStop()
        let pump = ExportPump<Int>(group: group, stop: stop, ready: { false }, next: { nil }, append: { _ in true }, finish: {})
        pump.arm(on: DispatchQueue(label: "test.pump.idle"))
        stop.cancel()
        XCTAssertEqual(group.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(stop.isCancelled)
    }

    func testACancelBeforeOrWhileAVersionIsBuiltExportsNothing() async throws {
        let take = try await makeVideo("Take.mp4")
        let old = try oldFile()
        let request = request(.version(TakeEditDocument()), take: take, output: old.url)
        // Queued, then cancelled before it starts.
        let queued = Task { try await ExportRunner.run(request, timeMap: { _, _ in nil }, onProgress: { _ in }) }
        queued.cancel()
        await assertThrows({ try await queued.value }) { XCTAssertTrue($0 is CancellationError) }
        // Cancelled once the recipe exists and nothing is written yet.
        var building: Task<Void, Error>?
        building = Task {
            try await ExportRunner.run(request, timeMap: { _, _ in building?.cancel(); return nil }, onProgress: { _ in })
        }
        await assertThrows({ try await building!.value }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try Data(contentsOf: old.url), old.data)
    }

    // MARK: EX1

    private func request(_ content: ExportRequest.Content, take: URL, output: URL,
                         edit: TakeEditDocument = TakeEditDocument()) -> ExportRequest {
        ExportRequest(content: content, take: take, output: output, format: .mp4, quality: .original, lengthSeconds: 2,
                      versionId: "v1", sendToSession: true, title: "Take", edit: edit)
    }

    func testAQueuedDraftRendersWhatItWasAskedForNotWhatTheTakeBecame() async throws {
        let take = try await makeVideo("Take.mp4", seconds: 4)
        var edit = TakeEditDocument()
        edit.trimEnd = 1
        let captured = request(.draft(try await recipe(take, edit: edit)), take: take,
                               output: directory.appendingPathComponent("Out.mp4"), edit: edit)
        TakeFolder.saveEdit(TakeEditDocument(), for: take)   // the person went on editing
        try await ExportRunner.run(captured, timeMap: { _, _ in nil }, onProgress: { _ in })
        let seconds = try await AVURLAsset(url: captured.output).load(.duration).seconds
        XCTAssertEqual(seconds, 1, accuracy: 0.2)
    }

    // MARK: EX5

    func testAVersionIsNotRenderedWithoutItsJoinedTakeOrMusic() async throws {
        let take = try await makeVideo("Take.mp4")
        var joined = TakeEditDocument()
        joined.joins = [.init(id: UUID(), path: directory.appendingPathComponent("Gone.mp4").path, trimStart: 0, trimEnd: 2)]
        await assertThrows({ _ = try await self.recipe(take, edit: joined) }) {
            XCTAssertEqual($0.localizedDescription, "The joined take Gone.mp4 is missing.")
        }
        var music = TakeEditDocument()
        music.music = .init(path: directory.appendingPathComponent("Song.m4a").path, volume: 1, start: 0, duration: 1,
                            clipStart: 0, clipEnd: 1, loops: false, fades: false)
        let old = try oldFile()
        let request = request(.version(music), take: take, output: old.url, edit: music)
        await assertThrows({ try await ExportRunner.run(request, timeMap: { _, _ in nil }, onProgress: { _ in }) }) {
            XCTAssertEqual($0 as? ExportProblem, .missingMusic("Song.m4a"))
        }
        XCTAssertEqual(try Data(contentsOf: old.url), old.data)
    }

    func testAMissingVoiceIsNeededUnlessItIsOffOrMuted() {
        let person = VoiceEntry(name: "Priya", userID: 1, file: "priya.m4a", firstHeardMs: 0, secondsHeard: 3)
        let phone = VoiceEntry(name: "Phone", userID: 2, file: "phone.m4a", firstHeardMs: 0, secondsHeard: 3, beside: true)
        let gone: (VoiceEntry) -> Bool = { _ in false }
        XCTAssertEqual(ExportRules.missingVoices(listed: [person, phone], saved: nil, exists: gone), ["priya.m4a"])
        var mix = VoiceMixSettings()
        mix.setMute(true, for: "priya.m4a")
        mix.setMute(false, for: "phone.m4a")
        XCTAssertEqual(ExportRules.missingVoices(listed: [person, phone], saved: mix, exists: gone), ["phone.m4a"])
        mix.useSeparate = false
        XCTAssertEqual(ExportRules.missingVoices(listed: [person, phone], saved: mix, exists: gone), [])
    }

    func testABlurIsNotRenderedWithoutTheScreenItHides() async throws {
        let take = try await makeVideo("Take.mp4")
        var edit = TakeEditDocument()
        edit.arrangement.edits.edits = [.blur(NormRect(x: 0, y: 0, width: 0.5, height: 0.5), start: 0, end: 2)]
        await assertThrows({ _ = try await self.recipe(take, edit: edit) }) {
            XCTAssertEqual($0.localizedDescription, "This take's editing files are gone. The blur needs them.")
        }
        var files = try await VersionRender.files(take: take, edit: edit)
        files.missingLayers = ["screen.mp4"]
        XCTAssertThrowsError(try ExportRecipeBuilder.build(edit: edit, files: files)) {
            XCTAssertEqual($0.localizedDescription, "The editing file screen.mp4 is missing. The blur needs it.")
        }
        // The editor's "Edit from layers" switch off shows and exports the recording's own picture, as before.
        files.layersOn = false
        XCTAssertNoThrow(try ExportRecipeBuilder.build(edit: edit, files: files))
        // Nothing decided about the layers: a missing one does not stop the video.
        XCTAssertNoThrow(try ExportRecipeBuilder.build(edit: TakeEditDocument(), files: files))
    }

    func testRemovingTheEditingFilesSaysWhatStopsWorking() {
        let message = EditingFilesRules.message(hasArrangement: true, stoppingVersions: [3, 1, 2], blurredVersions: [2],
                                                draftHasBlur: true)
        XCTAssertTrue(message.contains("The blur in your draft is dropped too."))
        XCTAssertTrue(message.contains("Versions 1, 2 and 3 will stop working."))
        XCTAssertTrue(message.contains("Version 2 has a blur that needs these files."))
        XCTAssertEqual(EditingFilesRules.message(hasArrangement: false), EditingFilesRules.confirmMessage)
    }

    // MARK: EX6

    /// The editor builds from its own state as a document and files; a saved version from what is on disk. One builder, so the
    /// same edit must give the same recipe.
    func testTheEditorAndASavedVersionBuildTheSameRecipe() async throws {
        let take = try await makeVideo("Take.mp4", seconds: 6)
        let second = try await makeVideo("Second.mp4", seconds: 3)
        let music = directory.appendingPathComponent("Song.m4a")
        try Data("x".utf8).write(to: music)
        var edit = TakeEditDocument()
        edit.trimStart = 0.5
        edit.cuts = [.init(id: UUID(), start: 2, end: 3)]
        edit.speed = [.init(id: UUID(), start: 3.5, end: 5, factor: 2)]
        edit.crop = NormRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        edit.joins = [.init(id: UUID(), path: second.path, trimStart: 0.2, trimEnd: 2.5)]
        edit.music = .init(path: music.path, volume: 0.4, start: 4, duration: 2, clipStart: 0, clipEnd: 2, loops: true, fades: true)
        edit.annotations = [.init(id: UUID(), kind: "text", rect: NormRect(x: 0, y: 0, width: 0.2, height: 0.1),
                                  start: 1, end: 4, text: "Hello", color: "red")]
        edit.effects = .init(clickRipples: true, keystrokes: true, autoZoom: true)
        edit.removals.hide(entryID: "chat-m1")
        TakeFolder.saveEdit(edit, for: take)

        let fromVersion = try await recipe(take, edit: edit)
        // What the editor holds: the clips it read on opening, its voices object, and nothing from layers for this take.
        var files = RecipeFiles(take: RecipeClip(url: take, duration: 6, size: size, events: RecordingEvents.load(for: take)))
        files.joins[edit.joins[0].id] = RecipeClip(url: second, duration: 3, size: size, events: nil)
        files.voices = EditorVoices().recipeVoices(take: take, saved: edit.voices)
        let fromEditor = try ExportRecipeBuilder.build(edit: TakeFolder.readEdit(of: take), files: files)

        let a = Mirror(reflecting: fromEditor).children.map { ($0.label ?? "", String(describing: $0.value)) }
        let b = Mirror(reflecting: fromVersion).children.map { ($0.label ?? "", String(describing: $0.value)) }
        XCTAssertEqual(a.count, b.count)
        for (mine, saved) in zip(a, b) { XCTAssertEqual(mine.1, saved.1, mine.0) }
        XCTAssertEqual(fromVersion.removals, edit.removals)
    }

    // MARK: EX7 EX8

    private func writeChat(for take: URL, at t: Double) {
        let layout = ProgramLayoutSnapshot(shot: "My stage", cameraShape: "rounded", chatOn: true, reactionsOn: true,
                                           chatRegion: nil, reactionsRegion: nil)
        ProgramLayoutStore.finish(ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [
            ProgramLayoutEntry(t: 0, layout: layout),
            ProgramLayoutEntry(t: t, chatShown: "m1", sender: "Priya", text: "Can you go back one slide?"),
        ]), for: take)
    }

    /// Bytes of one frame that are far from the plain grey of the fixture.
    private func drawn(_ url: URL, at seconds: Double) async throws -> Int {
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
        let base = Int(pixels[(5 * w + w - 5) * 4])
        return stride(from: 0, to: pixels.count, by: 4).filter { abs(Int(pixels[$0]) - base) > 40 }.count
    }

    func testAVersionUsesItsOwnCommentRemovalsNotTodays() async throws {
        let take = try await makeVideo("Take.mp4", seconds: 3)
        writeChat(for: take, at: 0.5)
        var removed = TimelineEdits()
        removed.hide(entryID: "chat-m1")
        // The version kept the message; the draft has since removed it.
        TakeFolder.saveRemovals(removed, for: take)
        let kept = directory.appendingPathComponent("Kept.mp4")
        try await export(try await recipe(take, edit: TakeEditDocument()), to: kept)
        let shown = try await drawn(kept, at: 2)
        XCTAssertGreaterThan(shown, 150)
        // The other way round: the version removed it, the draft brought it back.
        TakeFolder.saveRemovals(TimelineEdits(), for: take)
        var version = TakeEditDocument()
        version.removals = removed
        let gone = directory.appendingPathComponent("Gone.mp4")
        try await export(try await recipe(take, edit: version), to: gone)
        let hidden = try await drawn(gone, at: 2)
        XCTAssertLessThan(hidden, 20)
    }

    private final class Black: TakeFrameDrawing {
        func drawFrame(from request: AVAsynchronousVideoCompositionRequest, ids: TakeTrackIDs, at t: Double) -> CIImage {
            CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        }
    }

    func testAJoinedClipKeepsItsOwnChatWhenTheTakeHasLayers() async throws {
        let take = try await makeVideo("Take.mp4", seconds: 2)
        let joined = try await makeVideo("Joined.mp4", seconds: 3)
        writeChat(for: joined, at: 0.5)
        let screen = try await makeVideo("Layers/screen.mp4", seconds: 2)
        var document = LayerDocument(take: "Take.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        document.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "h264", status: "ok")
        let entry = TakeLayerEntry(kind: .screen, file: "screen.mp4", maskFile: nil, size: nil, startOffset: 0, status: .ok,
                                   reason: nil, hasMask: false)
        var program = TakeComposeSource(take: take, plan: TakeComposePlan(needs: [.screen], entries: [entry], movable: [], maskedCameras: []),
                                        timeline: ProgramLayoutTimeline(overlaysBurnedIn: false, entries: []), document: document,
                                        removed: TimelineEdits())
        program.folder = screen.deletingLastPathComponent()
        program.files = [.init(key: "screen", url: screen, offset: 0)]
        let urls = [take, joined]
        let pieces = EditComposition.wholeFilePieces(fileDurations: [2, 3])
        let built = try await EditComposition.build(urls: urls, pieces: pieces, program: program)
        let drawnByEditor = try XCTUnwrap(FinishedVideo.composedEdit(
            for: built, composer: Black(), crop: nil, post: nil,
            overlays: FinishedVideo.overlays(forEditOf: urls, pieces: pieces, speed: [])))
        let output = directory.appendingPathComponent("Out.mp4")
        try await FastExportEngine.render(asset: built.composition, videoComposition: drawnByEditor, audioMix: nil, to: output,
                                          fileType: .mp4, hevc: false, onProgress: { _ in })
        let before = try await drawn(output, at: 2.2)
        let after = try await drawn(output, at: 4)
        XCTAssertLessThan(before, 20)
        XCTAssertGreaterThan(after, 150, "the joined take's own message is drawn over it")
    }

    // MARK: A save that stops moving

    /// Stands in for the read that hangs inside AVFoundation: it returns only once its reader is cancelled.
    private final class Hang: @unchecked Sendable {
        private let lock = NSLock()
        private var readers: [AVAssetReader] = []
        private var reads = 0
        /// Which frame reads hang, counting across both tries.
        private let at: (Int) -> Bool
        var onHang: (Int) -> Void = { _ in }
        private(set) var hangs = 0

        init(at: @escaping (Int) -> Bool) { self.at = at }
        var opened: Int { lock.lock(); defer { lock.unlock() }; return readers.count }
        func open(_ reader: AVAssetReader) { lock.lock(); readers.append(reader); lock.unlock() }

        func read(_ output: AVAssetReaderOutput) -> CMSampleBuffer? {
            guard output is AVAssetReaderVideoCompositionOutput else { return output.copyNextSampleBuffer() }
            lock.lock()
            reads += 1
            let hangs = at(reads)
            if hangs { self.hangs += 1 }
            let (number, reader) = (self.hangs, readers.last)
            lock.unlock()
            guard hangs else { return output.copyNextSampleBuffer() }
            onHang(number)
            while reader?.status == .reading { usleep(5_000) }
            return nil
        }
    }

    /// Seconds 0-1, 2-3 and 4-5.5 of a recording, with sound: two jumps, so three stretches.
    private func cutUp(_ kept: [(Double, Double)] = [(0.0, 1.0), (2.0, 3.0), (4.0, 5.5)])
        async throws -> (asset: AVMutableComposition, video: AVVideoComposition, take: URL) {
        let take = try await makeVideo("Take.mp4", seconds: 6)
        let tone = directory.appendingPathComponent("Tone.caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 6 * 48_000))
        buffer.frameLength = buffer.frameCapacity
        // In a pool of its own: the file is complete only once it is closed.
        try autoreleasepool { try AVAudioFile(forWriting: tone, settings: format.settings).write(from: buffer) }

        let composition = AVMutableComposition()
        for (url, type) in [(take, AVMediaType.video), (tone, .audio)] {
            let asset = AVURLAsset(url: url)   // held: its track is no use once it has gone
            let found = try await asset.loadTracks(withMediaType: type)
            let source = try XCTUnwrap(found.first)
            let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid))
            var at = CMTime.zero
            for (from, to) in kept {
                let range = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600),
                                        end: CMTime(seconds: to, preferredTimescale: 600))
                try track.insertTimeRange(range, of: source, at: at)
                at = at + range.duration
            }
            withExtendedLifetime(asset) {}
        }
        let video = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: composition)
        return (composition, video, take)
    }

    private func save(_ made: (asset: AVMutableComposition, video: AVVideoComposition, take: URL), to out: URL, hang: Hang,
                      stallLimit: TimeInterval = 30, onProgress: @escaping (Double) -> Void = { _ in }) async throws {
        try await FastExportEngine.render(asset: made.asset, videoComposition: made.video, audioMix: nil, to: out,
                                          fileType: .mp4, hevc: false, stallLimit: stallLimit, firstStallLimit: 1,
                                          read: { hang.read($0) }, opened: { hang.open($0) }, onProgress: onProgress)
    }

    private func frames(_ url: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first), outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
        }
        return times.sorted()
    }

    func testASaveThatStopsMovingIsMadeAgainAndComesOutWhole() async throws {
        let made = try await cutUp()
        let before = try Data(contentsOf: made.take)
        let clean = directory.appendingPathComponent("Clean.mp4")
        try await save(made, to: clean, hang: Hang { _ in false })
        let hang = Hang { $0 == 40 }   // in the second stretch of the first try
        let out = directory.appendingPathComponent("Out.mp4")
        let lock = NSLock()
        var progress: [Double] = []
        try await save(made, to: out, hang: hang) { value in lock.lock(); progress.append(value); lock.unlock() }

        XCTAssertEqual(hang.hangs, 1)
        XCTAssertEqual(hang.opened, 4, "the sound's and two stretches', then one for everything")
        XCTAssertEqual(progress, progress.sorted(), "progress never goes back")
        XCTAssertGreaterThan(progress.last ?? 0, 0.9)
        let (got, wanted) = (try await frames(out), try await frames(clean))
        XCTAssertEqual(got, wanted)
        let length = try await AVURLAsset(url: out).load(.duration).seconds
        XCTAssertEqual(length, 3.5, accuracy: 0.1)
        XCTAssertEqual(try Data(contentsOf: made.take), before)
        XCTAssertEqual(names(), ["Take.mp4", "Tone.caf", "Clean.mp4", "Out.mp4"])
    }

    /// Read by stretches or by one reader (the second try), the same frames at the same times, cuts between frames too.
    func testReadingByStretchesGivesTheFramesOfOneReader() async throws {
        var made = try await cutUp([(0.0, 1.013), (2.0217, 2.9871), (4.5111, 5.5)])
        let video = try XCTUnwrap(made.video.mutableCopy() as? AVMutableVideoComposition)
        video.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid   // frames on a grid, as a composed take's are
        video.frameDuration = CMTime(value: 1, timescale: 60)
        made.video = video
        let split = directory.appendingPathComponent("Split.mp4"), one = directory.appendingPathComponent("One.mp4")
        try await save(made, to: split, hang: Hang { _ in false })
        let hang = Hang { $0 == 1 }
        try await save(made, to: one, hang: hang)
        XCTAssertEqual(hang.hangs, 1)
        let (got, wanted) = (try await frames(split), try await frames(one))
        XCTAssertEqual(got, wanted)
    }

    func testASaveThatStopsMovingTwiceEndsWithThePlainMessage() async throws {
        let made = try await cutUp()
        let before = try Data(contentsOf: made.take)
        let hang = Hang { _ in true }
        await assertThrows({
            try await self.save(made, to: self.directory.appendingPathComponent("Out.mp4"), hang: hang, stallLimit: 1)
        }) { XCTAssertEqual($0.localizedDescription, "Saving stopped moving, so it was ended. Try again.") }
        XCTAssertEqual(hang.hangs, 2, "two tries and no third")
        XCTAssertEqual(try Data(contentsOf: made.take), before)
        XCTAssertEqual(names(), ["Take.mp4", "Tone.caf"])
    }

    func testCancelInTheSecondTryEndsTheSave() async throws {
        let made = try await cutUp()
        let hang = Hang { _ in true }
        let out = directory.appendingPathComponent("Out.mp4")
        var job: Task<Void, Error>?
        hang.onHang = { if $0 == 2 { job?.cancel() } }
        job = Task { try await self.save(made, to: out, hang: hang) }
        await assertThrows({ try await job!.value }) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertEqual(hang.hangs, 2)
        XCTAssertEqual(names(), ["Take.mp4", "Tone.caf"])
    }

    func testAJumpStartsAStretchAndASpeedChangeDoesNot() async throws {
        let made = try await cutUp()
        let track = try XCTUnwrap(made.asset.tracks(withMediaType: .video).first)
        func starts() -> [Double] { ExportVideoSource.stretches(of: [track.segments]).map { $0.start.seconds } }
        XCTAssertEqual(starts(), [0, 1, 2])
        track.scaleTimeRange(CMTimeRange(start: CMTime(seconds: 2.25, preferredTimescale: 600),
                                         duration: CMTime(seconds: 1, preferredTimescale: 600)),
                             toDuration: CMTime(seconds: 0.5, preferredTimescale: 600))
        XCTAssertEqual(starts(), [0, 1, 2])
    }

    /// A layer whose file ends early holds its last picture: a reader that starts inside that hold hangs for good, so no
    /// stretch begins at the layer's own seams or inside the hold.
    func testAHeldLastPictureStartsNoStretch() async throws {
        let made = try await cutUp()
        let picture = try XCTUnwrap(made.asset.tracks(withMediaType: .video).first)
        let asset = AVURLAsset(url: made.take)
        let found = try await asset.loadTracks(withMediaType: .video)
        let source = try XCTUnwrap(found.first)
        let layer = try XCTUnwrap(made.asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
        // The file, then its last thirtieth held from 0.6 s to 2.5 s: across the picture's jump at 1 s and 2 s.
        try layer.insertTimeRange(CMTimeRange(start: .zero, duration: time(0.6)), of: source, at: .zero)
        try layer.insertTimeRange(CMTimeRange(start: time(5), duration: time(1.0 / 30)), of: source, at: time(0.6))
        layer.scaleTimeRange(CMTimeRange(start: time(0.6), duration: time(1.0 / 30)), toDuration: time(1.9))
        XCTAssertEqual(ExportVideoSource.stretches(of: [picture.segments, layer.segments]).map { $0.start.seconds }, [0])
        XCTAssertEqual(ExportVideoSource.stretches(of: [picture.segments]).map { $0.start.seconds }, [0, 1, 2])
        withExtendedLifetime(asset) {}
    }

    // MARK: EX9

    func testTheTimeMapNumbersTakesTheWayTheSessionDoes() {
        let takes = ["Take 1.mp4", "Take 2.mp4"].map { directory.appendingPathComponent($0) }
        let numbered = TimeMapRules.sources(files: takes, takes: takes, videoStarts: [],
                                            mapping: [.init(file: "Take 2.mp4", takeNo: 5)])
        XCTAssertEqual(numbered.map(\.takeNo), [1, 5])
        XCTAssertEqual(TimeMapRules.sources(files: takes, takes: takes, videoStarts: []).map(\.takeNo), [1, 2])
        XCTAssertNil(TimeMapRules.takeNumber(of: directory.appendingPathComponent("intro.mp4"), takes: takes))
    }
}
