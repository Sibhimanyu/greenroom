import CoreVideo
import XCTest

/// A model that needs no weights: the crop's first two bytes say where the person looks, and it answers with the angles
/// that send the gaze ray there.
private final class FakeNet: LabGazeNet, @unchecked Sendable {
    let method = LabGazeMethod.uniGazeH14
    let modelName = "Fake"
    var fails = false

    func angles(_ crop: [UInt8]) throws -> SIMD2<Double> {
        if fails { throw CocoaError(.featureUnsupported) }
        let x = Double(crop[0]) / 255, y = Double(crop[1]) / 255
        // From a face 600 mm straight ahead to the screen point.
        let dx = (0.5 - x) * LabGazeGeometry.nominalScreenMm.x, dy = y * LabGazeGeometry.nominalScreenMm.y
        let length = (dx * dx + dy * dy + 600 * 600).squareRoot()
        return SIMD2(asin(-dy / length), atan2(-dx, 600))
    }
}

/// The calibration with and without a model, the file, the models on disk and the queue (R44). No weights needed.
final class LabGazeCalibrationTests: XCTestCase {
    private func seen(_ t: Int, _ x: Double, _ y: Double) -> LabGazeSeen {
        var crop = [UInt8](repeating: 0, count: 6)
        crop[0] = UInt8((x * 255).rounded()); crop[1] = UInt8((y * 255).rounded())
        // The basic method's features move with the eyes too.
        return LabGazeSeen(frame: LabGazeFrame(t: t, features: [x, y, x, y, 0, 0, 0, 0.5, 0.5, 0.3], confidence: 1),
                           face: LabGazeFace(crop: crop, rotation: .identity, centre: SIMD3(0, 0, 600)))
    }

    private func capture() -> LabGazeCapture {
        let dots = LabGazeFitTests.dots
        let frames = stride(from: dots[0].startMs, to: dots.last!.endMs, by: 100).map { t -> LabGazeSeen in
            let d = dots.last { $0.startMs <= t }!
            return seen(t, d.x, d.y)
        }
        return LabGazeCapture(frames: frames, dots: dots, aspect: 1.6)
    }

    func testWithAModelTheTwoNumberFitIsUsed() throws {
        let made = try XCTUnwrap(LabGazeCalibration.make(capture(), net: FakeNet()))
        XCTAssertEqual(made.method, .uniGazeH14)
        XCTAssertLessThan(made.errorPercent, 3)
        XCTAssertEqual(made.delayMs, 0)
        let sample = try XCTUnwrap(made.predict(LabGazeObservation(seen(0, 0.3, 0.6), net: FakeNet())))
        XCTAssertEqual(sample.x, 0.3, accuracy: 0.03)
        XCTAssertEqual(sample.y, 0.6, accuracy: 0.03)
        // No face, closed eyes or a bad pose: nothing, not a guess.
        XCTAssertNil(made.predict(LabGazeObservation(t: 0, confidence: 1, features: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0])))
        // A model that reads something far off the screen did not read the face.
        XCTAssertNil(made.predict(LabGazeObservation(t: 0, confidence: 1, point: SIMD2(30, 30))))
    }

    func testWithoutAModelOrWhenItFailsTheBasicMethodIsUsedWithAnHonestError() throws {
        let broken = FakeNet(); broken.fails = true
        for net in [nil, broken] as [LabGazeNet?] {
            let made = try XCTUnwrap(LabGazeCalibration.make(capture(), net: net))
            XCTAssertEqual(made.method, .vision)
            XCTAssertGreaterThan(made.errorPercent, 0)
            XCTAssertNotNil(made.predict(LabGazeObservation(t: 0, confidence: 1, features: [0.5, 0.5, 0.5, 0.5, 0, 0, 0, 0.5, 0.5, 0.3])))
        }
    }

    private func job(_ capture: LabGazeCapture?) -> LabGazeJob {
        LabGazeJob(take: URL(fileURLWithPath: "/nonexistent/Take 1"), device: "d1", folderName: "Pixel",
                   camera: URL(fileURLWithPath: "/nonexistent/camera.mov"), aspect: 1.6, capture: capture)
    }

    private func takeObservations(_ net: LabGazeNet?) throws -> [LabGazeObservation] {
        try (0..<20).map { try LabGazeObservation(seen($0 * 100, 0.7, 0.4), net: net) }
    }

    func testTheAfterTakePassCalibratesOnWhatTheCalibrationSaw() throws {
        let net = FakeNet()
        let file = try LabGazeAnalyzer.file(takeObservations(net), dots: LabGazeFitTests.dots, job: job(capture()), net: net)
        XCTAssertEqual(file.method, "unigaze-h14")
        XCTAssertEqual(file.model, "Fake")
        XCTAssertEqual(file.t.count, 20)
        XCTAssertEqual(file.x[10], 0.7, accuracy: 0.03)
        XCTAssertEqual(file.calibration?.errorPercent, file.calibration?.honestErrorPercent)
        XCTAssertEqual(file.delayMs, 0)
        // Without a model, the basic method from the same calibration.
        let basic = try LabGazeAnalyzer.file(takeObservations(nil), dots: LabGazeFitTests.dots, job: job(capture()), net: nil)
        XCTAssertEqual(basic.method, "vision-features")
        XCTAssertNil(basic.model)
        XCTAssertFalse(basic.t.isEmpty)
    }

    func testATakeCalibratedFromItsOwnDotsAndOneThatCannotBe() throws {
        let net = FakeNet()
        let own = try capture().frames.map { try LabGazeObservation($0, net: net) }
        let file = try LabGazeAnalyzer.file(own, dots: LabGazeFitTests.dots, job: job(nil), net: net)
        XCTAssertNotNil(file.calibration)
        let none = try LabGazeAnalyzer.file([], dots: LabGazeFitTests.dots, job: job(nil), net: net)
        XCTAssertNil(none.calibration)
        XCTAssertTrue(none.t.isEmpty)
    }

    func testTheDelayIsTakenOutOfTheTimes() {
        let s = [0, 300, 500].map { LabGazeSample(t: $0, x: 0, y: 0, confidence: 1) }
        XCTAssertEqual(LabGazeAnalyzer.shifted(s, byMs: 300).map(\.t), [0, 200])
        XCTAssertEqual(LabGazeAnalyzer.shifted(s, byMs: 0).map(\.t), [0, 300, 500])
    }

    func testOldGazeFilesStillOpenAndNewOnesKeepTheirFields() throws {
        let old = #"{"v":1,"experimental":true,"calibration":{"errorPercent":6.5,"frames":90},"t":[0,100],"x":[0.1,0.2],"y":[0.3,0.4],"c":[1,1]}"#
        let opened = try JSONDecoder().decode(LabGazeRules.File.self, from: Data(old.utf8))
        XCTAssertNil(opened.method)
        XCTAssertNil(opened.calibration?.honestErrorPercent)
        XCTAssertEqual(LabGazeRules.samples(opened).count, 2)
        let made = try XCTUnwrap(LabGazeCalibration.make(capture(), net: FakeNet()))
        let file = LabGazeRules.file([LabGazeSample(t: 5, x: 0.5, y: 0.5, confidence: 1)], calibration: made, model: "Fake")
        let back = try JSONDecoder().decode(LabGazeRules.File.self, from: JSONEncoder().encode(file))
        XCTAssertEqual(back, file)
        XCTAssertEqual(back.calibration?.honestErrorPercent, made.errorPercent)
        XCTAssertEqual(back.v, 1)
    }

    func testTheNoteSaysHowTheErrorWasMeasured() {
        XCTAssertTrue(LabHeatmapRules.gazeNote(calibrationErrorPercent: 5, hasGaze: true).text.contains("left out of the fit"))
        XCTAssertTrue(LabHeatmapRules.gazeNote(calibrationErrorPercent: 5, hasGaze: true, honest: false).text.contains("real error is larger"))
        XCTAssertTrue(LabHeatmapRules.gazeNote(calibrationErrorPercent: 5, hasGaze: true, basic: true).text.contains("Basic method"))
    }

    // MARK: The models on disk

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gaze-models-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testModelsAreFoundByNameAndOneThatWillNotLoadIsRefused() throws {
        let dir = try folder()
        XCTAssertFalse(LabGazeModels.installed(.h14, in: dir))
        XCTAssertThrowsError(try LabGazeModels.compiled(.h14, in: dir))
        let broken = dir.appendingPathComponent("UniGazeH14.mlpackage", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        XCTAssertTrue(LabGazeModels.installed(.h14, in: dir))
        XCTAssertFalse(LabGazeModels.installed(.b16, in: dir))
        XCTAssertThrowsError(try LabGazeModels.compiled(.h14, in: dir), "an empty package does not compile")
    }

    /// Only where the weights are: GREENROOM_LAB_MODELS_DIR points at them.
    func testTheRealModelsAnswerWithTwoAngles() throws {
        guard ProcessInfo.processInfo.environment[LabGazeModels.directoryVariable] != nil, LabGazeModels.installed(.b16) else {
            throw XCTSkip("no gaze models: set \(LabGazeModels.directoryVariable)")
        }
        let net = try XCTUnwrap(LabGazeModels.net(.b16))
        let a = try net.angles([UInt8](repeating: 128, count: 224 * 224 * 3))
        XCTAssertLessThan(abs(a.x), 1.6)
        XCTAssertLessThan(abs(a.y), 1.6)
    }

    // MARK: The live watcher

    func testWhileOnePictureIsReadOnlyTheNewestWaits() {
        let lock = NSLock()
        var seenAt: [Int] = []
        let started = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0)
        let tap = LabLiveGaze(see: { _, t in
            lock.lock(); let first = seenAt.isEmpty; seenAt.append(t); lock.unlock()
            if first { started.signal(); go.wait() }
            return LabGazeSeen(frame: LabGazeFrame(t: t, features: nil, confidence: 0))
        }, net: { nil })
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &buffer)
        func offer(_ t: Double) { tap.offer(LabPicture(buffer: buffer!, hostTime: t)) }
        offer(1)
        started.wait()
        offer(1.05)   // too soon after the last one: not taken at all
        offer(1.2); offer(1.3); offer(1.4)
        go.signal()
        tap.drain()
        XCTAssertEqual(seenAt, [1000, 1400])
    }
}

/// The background pass: one at a time, held during a take, cancellable.
@MainActor
final class LabGazeQueueTests: XCTestCase {
    private func job(_ device: String, take: String = "/tmp/lab/Take 1") -> LabGazeJob {
        LabGazeJob(take: URL(fileURLWithPath: take), device: device, folderName: device,
                   camera: URL(fileURLWithPath: "/nonexistent/\(device).mov"), aspect: 1.6, capture: nil)
    }

    private func wait(_ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(10)
        while !done(), Date() < end { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done())
    }

    func testItRunsEveryMachineAndSaysHowFarItIs() async throws {
        let queue = LabGazeQueue(work: { _, _, progress in
            progress(0.5)
            try await Task.sleep(nanoseconds: 50_000_000)
            return true
        })
        let take = job("a").take
        queue.enqueue(job("a")); queue.enqueue(job("b")); queue.enqueue(job("a"))
        XCTAssertEqual(queue.state(for: take), .running(0))
        try await wait { queue.state(for: take) == .running(0.75) }
        try await wait { queue.state(for: take) == .idle }
        XCTAssertEqual(queue.written, 2)
    }

    func testNothingIsReadWhileATakeRecordsAndCancelStopsIt() async throws {
        let queue = LabGazeQueue(work: { _, hold, _ in
            try await hold.wait()
            try await Task.sleep(nanoseconds: 30_000_000)
            return true
        })
        let take = job("a").take
        queue.setRecording(true)
        queue.enqueue(job("a"))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(queue.isHeld)
        XCTAssertEqual(queue.written, 0)
        queue.cancel(take: take)
        XCTAssertEqual(queue.state(for: take), .idle)
        queue.setRecording(false)
        // The next take still runs, and the cancelled one wrote nothing.
        queue.enqueue(job("b", take: "/tmp/lab/Take 2"))
        try await wait { queue.written == 1 }
        XCTAssertEqual(queue.state(for: take), .idle)
    }

    func testAFailureIsSaid() async throws {
        let queue = LabGazeQueue(work: { _, _, _ in throw CocoaError(.fileReadCorruptFile) })
        queue.enqueue(job("a"))
        try await wait { queue.state(for: self.job("a").take) == .failed(LabGazeQueue.failedWords) }
    }
}
