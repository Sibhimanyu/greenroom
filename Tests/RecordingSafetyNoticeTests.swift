import Foundation
import XCTest

/// Spec: studio-recording R130 (no picture), R131 (extra microphones), R132 (live logs).
final class RecordingSafetyNoticeTests: XCTestCase {

    func testAnOutageIsSaidOnceAndClearsOnRecovery() {
        func notice(_ start: TimeInterval?, _ now: TimeInterval, rolling: Bool = true, notified: Bool = false) -> PictureOutageRules.Notice {
            PictureOutageRules.notice(outageStart: start, now: now, rolling: rolling, notified: notified)
        }
        XCTAssertEqual(notice(100, 104.9), .none)
        XCTAssertEqual(notice(100, 105), .say)
        XCTAssertEqual(notice(100, 200, notified: true), .none, "once per outage")
        XCTAssertEqual(notice(nil, 201, notified: true), .clear)
        XCTAssertEqual(notice(100, 200, rolling: false), .none)
        XCTAssertEqual(notice(100, 200, rolling: false, notified: true), .clear)
        XCTAssertEqual(notice(nil, 200), .none)
    }

    func testTheCameraOutageStartsAtItsLastPicture() {
        func start(_ ages: [TimeInterval?], _ previous: TimeInterval? = nil) -> TimeInterval? {
            PictureOutageRules.cameraOutageStart(ages: ages, now: 100, previous: previous)
        }
        XCTAssertNil(start([]))
        XCTAssertNil(start([0.1, 1.9]))
        XCTAssertEqual(start([0.1, 8]), 92)
        XCTAssertEqual(start([nil]), 100)
        XCTAssertEqual(start([nil], 90), 90)
    }

    func testAnExtraMicrophoneIsTriedAgainUntilItIsBack() {
        var link = ExtraMicLink()
        link.attempting(now: 0)
        XCTAssertFalse(link.due(auth: .authorized, now: 100), "an open is still running")
        XCTAssertEqual(link.answered(.failed("busy")), .sayFailed)
        XCTAssertFalse(link.due(auth: .authorized, now: 1))
        XCTAssertTrue(link.due(auth: .authorized, now: 100))
        link.attempting(now: 100)
        XCTAssertEqual(link.answered(.failed("busy")), .none, "a failure is said once")
        link.attempting(now: 200)
        XCTAssertEqual(link.answered(.running("A mic")), .sayBack)
        XCTAssertFalse(link.due(auth: .authorized, now: 400))
        XCTAssertTrue(link.lost())
        XCTAssertFalse(link.lost(), "one notification per loss")
        XCTAssertTrue(link.due(auth: .authorized, now: 400))
        link.attempting(now: 400)
        XCTAssertEqual(link.answered(.noDevice), .none)
        link.attempting(now: 500)
        XCTAssertEqual(link.answered(.running("A mic")), .sayBack)
    }

    func testAFirstOpenSaysNothing() {
        var link = ExtraMicLink()
        link.attempting(now: 0)
        XCTAssertEqual(link.answered(.running("A mic")), .none)
    }

    func testTheLiveLogGoesOnlyOnceTheFinalFileIsWritten() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finishlog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lines = dir.appendingPathComponent("take.chat.jsonl")
        try Data("{}\n".utf8).write(to: lines)
        TakeFiles.finishLog(lines: lines) { false }
        XCTAssertTrue(FileManager.default.fileExists(atPath: lines.path))
        TakeFiles.finishLog(lines: lines) { true }
        XCTAssertFalse(FileManager.default.fileExists(atPath: lines.path))
    }
}
