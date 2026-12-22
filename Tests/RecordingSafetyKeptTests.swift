import AVFoundation
import CoreImage
import XCTest

// Spec: studio-recording R127 to R129. What was recorded is kept when something later fails, with small real files.

final class LayersKeptTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("layers-kept-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func frame() -> StageLayerFrame {
        let scene = LayerScene(shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0, bottomInset: 0,
                                                                                       cutoutHeightFraction: 0, cutoutRightInset: 0),
                               showsContent: true, showsCamera: false, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "",
                               background: "Normal", backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil, cameraRect: nil,
                               plateRect: nil, screenSourceSize: nil, cameraSourceSize: nil, cameraSourceRect: nil,
                               whiteboardMode: false, marksPresent: false, alpha: "none")
        let screen = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        return StageLayerFrame(time: .zero, screen: screen, screenSeq: 1, marks: nil, camera: nil, cameraPTS: nil, mask: nil, scene: scene)
    }

    func testLowDiskFinishesTheLayersAndSaysSoOnce() async throws {
        var notices: [String] = []
        let layers = TakeLayers(folder: folder, takeName: "T.mp4", canvas: CGSize(width: 640, height: 360), frameRate: 30,
                                freeBytes: { nil }, log: { _ in }, notify: { notices.append($0) })
        let first = CMTime(seconds: 100, preferredTimescale: 600)
        layers.setFirstFrame(first)
        for i in 0..<30 {
            layers.offer(frame(), mapped: first + CMTime(value: Int64(i), timescale: 30))
            try await Task.sleep(nanoseconds: 33_000_000)
        }
        layers.stopForLowDisk()
        layers.stopForLowDisk()
        let summary = await layers.finish()
        XCTAssertTrue(summary.kept)
        XCTAssertEqual(notices, [LayerRules.lowDiskNotice])

        let doc = try XCTUnwrap(LayerStore.readFinal(in: folder))
        let screen = try XCTUnwrap(doc.tracks.screen)
        XCTAssertEqual(screen.status, "short")
        XCTAssertGreaterThan(try XCTUnwrap(screen.seconds), 0.5)
        let url = folder.appendingPathComponent(screen.file)
        let length = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertGreaterThan(length, 0.5, "finished, not cancelled: the file is there and plays")

        let manifest = TakeLayerManifest(document: doc) { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        XCTAssertEqual(manifest.entry(.screen)?.status, .short)
        XCTAssertNotNil(TakeLayerRules.cannotEditLine(manifest))
    }

    func testAShortLayerSendsTheTakeToTheRecording() {
        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        doc.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hvc1", status: "short", seconds: 60)
        var timeline = ProgramLayoutTimeline()
        _ = timeline.noteLayout(ProgramLayoutSnapshot(shot: "s", cameraShape: "rounded", chatOn: false, reactionsOn: false, chatRegion: nil, reactionsRegion: nil, boxes: [ProgramLayoutSnapshot.Box(
            role: "mainScreen", sources: ["ownerScreen"], rect: LayerRect(x: 0, y: 0, width: 1920, height: 1080), radius: 0,
            border: false, fit: "fit", nameChip: false)]), at: 0)
        let manifest = TakeLayerManifest(document: doc) { _ in true }
        timeline.overlaysBurnedIn = false
        let line = TakeComposeRules.decide(manifest: manifest, timeline: timeline).line
        XCTAssertEqual(line, "The screen stops part way through this take, so it is edited from the recording.")
    }

    func testRecoveryMarksALayerThatEndsEarlyShort() throws {
        let header = LayerStore.headerEvent(canvas: LayerSize(width: 1920, height: 1080), frameRate: 30)
        let doc = try XCTUnwrap(LayerRecovery.document(take: "T.mp4", lines: [header], files: [
            LayerFileFact(name: LayerStore.screenName, seconds: 60), LayerFileFact(name: LayerStore.cameraAlphaName, seconds: 598),
        ], fallbackCanvas: nil, fallbackFrameRate: nil, takeSeconds: 600))
        XCTAssertEqual(doc.tracks.screen?.status, "short")
        XCTAssertEqual(doc.tracks.camera?.status, "ok", "a crash's last fragments are not a short layer")
    }
}

final class VoicesKeptTests: XCTestCase {
    private var folder: URL!
    private let queue = DispatchQueue(label: "voices-kept")

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("voices-kept-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func make(log: @escaping (String) -> Void = { _ in }) -> TakeVoices {
        TakeVoices(folder: folder, ownerName: "Sam", ownerUserID: 1, queue: queue,
                   lookup: { _, done in done("Priya") }, log: log)
    }

    /// `seconds` of a tone, in 100 ms stereo blocks from `from`.
    private func speak(_ voices: TakeVoices, _ speaker: TakeVoices.Speaker, from: Double, seconds: Double) async throws {
        let block = (0..<9600).map { Float(sin(Double($0 / 2) * 0.05)) * 0.3 }
        for i in 0..<Int(seconds * 10) {
            queue.sync { voices.add(speaker, stereo: block, at: from + Double(i) * 0.1) }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testAFailedVoiceIsKeptWithItsReadableLengthAndTheLogSaysWhatItCosts() async throws {
        var lines: [String] = []
        let voices = make { lines.append($0) }
        queue.sync { voices.setFirstFrame(0) }
        let mic = TakeVoices.Speaker.extraMic(uid: "u", name: "USB mic")
        try await speak(voices, mic, from: 0, seconds: 5)
        try await Task.sleep(nanoseconds: 500_000_000)
        queue.sync { voices.markFailedForTesting(mic) }
        let entries = await voices.finish(totalSeconds: 8)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.beside, true)
        XCTAssertGreaterThan(entry.secondsHeard, 1)
        XCTAssertLessThanOrEqual(entry.secondsHeard, 5.1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(entry.file).path))
        XCTAssertTrue(lines.contains { $0.contains("that track stops there") })
        XCTAssertFalse(lines.contains { $0.contains("only in the recording") })
    }

    func testLosingTheMeetingKeepsWhatWasSavedAndTheOwnerGoesOn() async throws {
        let voices = make()
        queue.sync { voices.setFirstFrame(0) }
        try await speak(voices, .user(7), from: 0, seconds: 1)
        try await speak(voices, .owner, from: 0, seconds: 1)
        queue.sync { voices.closeMeetingVoices() }
        try await speak(voices, .user(7), from: 1, seconds: 1)
        try await speak(voices, .user(8), from: 1, seconds: 1)
        try await speak(voices, .owner, from: 1, seconds: 1)
        let entries = await voices.finish(totalSeconds: 2)
        XCTAssertEqual(entries.map(\.userID).sorted(), [1, 7], "no new voice after the loss")
        let priya = try XCTUnwrap(entries.first { $0.userID == 7 })
        let owner = try XCTUnwrap(entries.first { $0.userID == 1 })
        XCTAssertEqual(priya.secondsHeard, 1, accuracy: 0.15)
        XCTAssertEqual(owner.secondsHeard, 2, accuracy: 0.15)
    }

    func testTheLiveListNamesTracksForRecoveryAndGoesAtANormalEnd() async throws {
        let voices = make()
        queue.sync { voices.setFirstFrame(0) }
        try await speak(voices, .phoneMic(id: "p", name: "Pixel mic"), from: 0, seconds: 1)
        let live = VoiceStore.loadLive(in: folder)
        XCTAssertEqual(live.map(\.name), ["Pixel mic"])
        XCTAssertEqual(live.map(\.beside), [true])
        let recovered = VoiceRecovery.entries(files: [VoiceFileFact(file: live[0].file, seconds: 61)], existing: [], live: live)
        XCTAssertEqual(recovered.first?.beside, true)
        XCTAssertEqual(recovered.first?.secondsHeard, 61)
        XCTAssertTrue(VoiceLaneOrder.besideRecordingSound(recovered))
        _ = await voices.finish(totalSeconds: 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(VoiceStore.liveName).path))
        XCTAssertEqual(VoiceStore.decode(try Data(contentsOf: VoiceStore.listURL(in: folder)))?.count, 1)
    }
}
