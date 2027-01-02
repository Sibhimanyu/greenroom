import AVFoundation
import CoreImage
import XCTest

/// What was recorded is kept when something later fails: a writer that raises or never answers, a full disk, a voice
/// file that did not close, a process number used again.
final class LabRecordingSafetyTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lab-safety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        StageEncoder.testBeforeEnd = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func encoder(_ name: String) throws -> StageEncoder {
        let encoder = try StageEncoder(output: .file(folder.appendingPathComponent(name)), size: CGSize(width: 320, height: 240),
                                       frameRate: 30, withAudio: false)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        XCTAssertTrue(encoder.appendVideo(try XCTUnwrap(buffer), at: .zero))
        return encoder
    }

    func testAnExceptionFromTheWriterIsAFailureAndNotACrash() async throws {
        let encoder = try encoder("raises.mov")
        StageEncoder.testBeforeEnd = { _ in NSException(name: .genericException, reason: "not now").raise() }
        _ = await encoder.finish(timeout: 5)
        XCTAssertEqual(encoder.failure, "the video writer refused: not now")
    }

    func testAWriterThatNeverAnswersIsLeftAlone() async throws {
        let encoder = try encoder("slow.mov")
        let held = DispatchSemaphore(value: 0)
        StageEncoder.testBeforeEnd = { _ in held.wait() }
        let closed = await encoder.finish(timeout: 0.1)
        XCTAssertFalse(closed)
        XCTAssertEqual(encoder.failure, StageEncoder.notClosed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("slow.mov").path))
        held.signal()
    }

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

    func testAFullDiskFinishesTheLayerAndKeepsIt() async throws {
        let layers = TakeLayers(folder: folder, takeName: "T", canvas: CGSize(width: 640, height: 360), frameRate: 30,
                                freeBytes: { nil }, log: { _ in })
        let first = CMTime(seconds: 100, preferredTimescale: 600)
        layers.setFirstFrame(first)
        for i in 0..<30 {
            layers.offer(frame(), mapped: first + CMTime(value: Int64(i), timescale: 30))
            try await Task.sleep(nanoseconds: 33_000_000)
        }
        layers.stopForLowDisk()
        let summary = await layers.finish()
        XCTAssertTrue(summary.kept)

        let document = try XCTUnwrap(LayerStore.readFinal(in: folder))
        let screen = try XCTUnwrap(document.tracks.screen)
        XCTAssertEqual(screen.status, "short")
        XCTAssertGreaterThan(try XCTUnwrap(screen.seconds), 0.5)
        let length = try await AVURLAsset(url: folder.appendingPathComponent(screen.file)).load(.duration).seconds
        XCTAssertGreaterThan(length, 0.5, "finished, not cancelled")

        let manifest = TakeLayerManifest(document: document) { FileManager.default.fileExists(atPath: self.folder.appendingPathComponent($0).path) }
        XCTAssertEqual(manifest.entry(.screen)?.status, .short)
        XCTAssertNotNil(TakeLayerRules.cannotEditLine(manifest))
    }

    func testAVoiceWhoseWriterFailedKeepsWhatItWrote() async throws {
        let queue = DispatchQueue(label: "lab.test.voices")
        let voices = TakeVoices(folder: folder, ownerName: "Control room", ownerUserID: 0, queue: queue,
                                lookup: { _, done in done(nil) }, log: { _ in })
        let speaker = TakeVoices.Speaker.phoneMic(id: "a", name: "Laptop 1 mic")
        let block = [Float](repeating: 0.2, count: 480 * 2)
        queue.sync { voices.setFirstFrame(0) }
        for i in 0..<300 {
            queue.sync { voices.add(speaker, stereo: block, at: Double(i) / 100) }
            try await Task.sleep(nanoseconds: 3_000_000)
        }
        queue.sync { voices.markFailedForTesting(speaker) }
        let entries = await voices.finish(totalSeconds: 3)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(entry.file).path))
        XCTAssertGreaterThan(entry.secondsHeard, 0)
    }

    func testAProcessNumberUsedAgainDoesNotOwnTheTake() {
        let started = Date(timeIntervalSince1970: 1_000)
        func owned(_ began: Date?, startedAt: Date?) -> Bool {
            CrashRecoveryRules.isOwnedByLiveProcess(markerPID: 7, selfPID: 8, startedAt: startedAt, isRunning: { _ in true },
                                                    processStart: { _ in began })
        }
        XCTAssertTrue(owned(Date(timeIntervalSince1970: 900), startedAt: started))
        XCTAssertFalse(owned(Date(timeIntervalSince1970: 2_000), startedAt: started))
        XCTAssertTrue(owned(nil, startedAt: started))
        XCTAssertTrue(owned(Date(timeIntervalSince1970: 2_000), startedAt: nil))
        XCTAssertNotNil(CrashRecovery.processStart(getpid()))
    }

    func testTheDiskCheckDoesNotFollowTheWallClock() {
        var every = SteadyInterval()
        XCTAssertTrue(every.due(after: 5, now: 10))
        XCTAssertFalse(every.due(after: 5, now: 15))
        XCTAssertTrue(every.due(after: 5, now: 15.1))
    }
}
