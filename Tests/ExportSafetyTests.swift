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
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixels = buffer!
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
