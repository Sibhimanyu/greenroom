import AVFoundation
import XCTest

/// Night 6: Stop always saves, however many people there are. Stand-in writers that answer late, never, or by
/// raising; no device.
final class RoomManyPeopleTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("many-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        StageEncoder.testBeforeEnd = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func encoder(_ name: String, width: Int = 320) throws -> StageEncoder {
        let e = try StageEncoder(output: .file(folder.appendingPathComponent(name)), size: CGSize(width: width, height: 180),
                                 frameRate: 30, withAudio: false)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, 180, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        XCTAssertTrue(e.appendVideo(try XCTUnwrap(buffer), at: CMTime(value: 1, timescale: 30)))
        return e
    }

    func testAWriterThatNeverAnswersIsGivenUpAndTheOthersClose() async throws {
        let stuck = DispatchSemaphore(value: 0)
        defer { for _ in 0..<40 { stuck.signal() } }
        StageEncoder.testBeforeEnd = { if $0.width == 322 { stuck.wait() } }
        // More than Swift has shared threads: blocked on those, not even the time limit would run.
        let silent = try (0..<20).map { try encoder("s\($0).mp4", width: 322) }
        let healthy = try encoder("ok.mp4")
        let from = Date()
        await withTaskGroup(of: Void.self) { group in
            for e in silent { group.addTask { let closed = await e.finish(timeout: 1); XCTAssertFalse(closed) } }
            group.addTask { let closed = await healthy.finish(timeout: 5); XCTAssertTrue(closed) }
        }
        XCTAssertLessThan(Date().timeIntervalSince(from), 4)
        XCTAssertEqual(silent[0].failure, StageEncoder.notClosed)
        XCTAssertNil(healthy.failure)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("s0.mp4").path), "what is on disk is kept")
    }

    func testAWriterThatAnswersLateButInTimeCloses() async throws {
        StageEncoder.testBeforeEnd = { _ in Thread.sleep(forTimeInterval: 0.3) }
        let e = try encoder("late.mp4")
        let closed = await e.finish(timeout: 5)
        XCTAssertTrue(closed)
        XCTAssertNil(e.failure)
    }

    func testAWriterThatRaisesIsAFailedFileAndNothingElse() async throws {
        StageEncoder.testBeforeEnd = { _ in NSException(name: .internalInconsistencyException, reason: "made up", userInfo: nil).raise() }
        let e = try encoder("raises.mp4")
        _ = await e.finish(timeout: 5)
        XCTAssertEqual(e.failure, "the video writer refused: made up")
    }

    func testWorkThatDoesNotAnswerIsNotWaitedFor() async {
        let from = Date()
        let done = await StageEncoder.within(0.2) { try? await Task.sleep(nanoseconds: 3_000_000_000) }
        XCTAssertFalse(done)
        XCTAssertLessThan(Date().timeIntervalSince(from), 2)
        let quick = await StageEncoder.within(5) {}
        XCTAssertTrue(quick)
    }

    func testThoseOnThePictureGetAFileFirst() {
        XCTAssertEqual(PeopleLayerRules.fileOrder([4, 1, 9, 2], onAir: [9, 2]), [2, 9, 1, 4])
        XCTAssertLessThanOrEqual(PeopleLayerRules.maxFiles, 9, "12 is the most that closed on an M5 Pro, with three other files")
    }
}

/// A Mac that carries fewer video files than were asked of it. The stand-in encoder is slow: while more people's files
/// are open than it carries, the recording loses frames.
final class RoomCarefulPeopleTests: XCTestCase {
    private func run(carries: Int, limit: Int, windows: Int = 40) -> (open: Int, most: Int, lastDropAt: Int, stops: Int) {
        var rules = PeopleShedding()
        var open: [UInt32] = [], dropped = 0, most = 0, lastDropAt = 0, stops = 0
        var next: UInt32 = 1
        for tick in 0..<(windows * 20) {
            let t = Double(tick) * 0.1
            if open.count > carries { dropped += 1; lastDropAt = tick }
            while next <= 25, rules.mayOpen(open: open.count, limit: limit, at: t, mp4Dropped: dropped) {
                open.append(next); next += 1
            }
            let candidates = open.enumerated().map { PeopleShedding.Candidate(id: $1, onAir: $0 == 0, lastOnAir: $0 == 0 ? t : nil, order: $0) }
            if let who = rules.step(at: t, mp4Dropped: dropped, peopleDropped: 0, candidates: candidates) {
                if stops == 0 { XCTAssertNotEqual(who, 1, "the one shown is the last to go") }
                open.removeAll { $0 == who }
                stops += 1
            }
            most = max(most, open.count)
        }
        return (open.count, most, lastDropAt, stops)
    }

    func testAMacThatCarriesThemAllGetsThemAllAndStopsNobody() {
        let r = run(carries: 8, limit: 8)
        XCTAssertEqual(r.open, 8)
        XCTAssertEqual(r.stops, 0)
    }

    func testASlowEncoderShedsOneAtATimeUntilTheRecordingIsLevelAndOpensNoMore() {
        let r = run(carries: 5, limit: 8)
        XCTAssertEqual(r.open, 5)
        XCTAssertEqual(r.most, 6, "one too many at the most: files are opened one by one")
        XCTAssertEqual(r.stops, 1)
        XCTAssertLessThan(r.lastDropAt, 200, "level within 20 s")
    }

    func testAMuchSlowerOneIsBroughtDownOneAtATime() {
        let r = run(carries: 1, limit: 4)
        XCTAssertEqual(r.open, 1)
        XCTAssertEqual(r.stops, 3)
        XCTAssertLessThan(r.lastDropAt, 200)
    }

    func testPlainAndIntelMacsStartLower() {
        XCTAssertEqual(PeopleLayerRules.fileLimit(chip: "Apple M1"), 4)
        XCTAssertEqual(PeopleLayerRules.fileLimit(chip: "Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz"), 4)
        XCTAssertEqual(PeopleLayerRules.fileLimit(chip: "Apple M5 Pro"), 8)
        XCTAssertEqual(PeopleLayerRules.fileLimit(chip: "Apple M2 Ultra"), 8)
    }
}
