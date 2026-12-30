import XCTest

/// session.log: one open file, every line on disk at once and in order, one old file; and which of a held stream's
/// reopenings are said.
final class RoomSessionLogTests: XCTestCase {

    private var folder: URL!
    private var url: URL { folder.appendingPathComponent("session.log") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-log-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func lines(_ url: URL) -> [String] {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func words(_ url: URL) -> [String] { lines(url).map { String($0.drop { $0 != " " }.dropFirst()) } }

    func testALineIsOnDiskAtOnceAfterAStampAndTheFolderIsMade() {
        let log = SessionLogFile(url: url)
        log.write("one")
        log.write("two \u{2019}")
        XCTAssertEqual(words(url), ["one", "two \u{2019}"])
        XCTAssertNotNil(lines(url)[0].range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z "#, options: .regularExpression))
    }

    func testAFileThatWasDeletedOrMovedIsNotWrittenInto() throws {
        let log = SessionLogFile(url: url)
        log.write("one")
        try FileManager.default.removeItem(at: url)
        log.write("two")
        XCTAssertEqual(words(url), ["two"])
        let aside = folder.appendingPathComponent("aside.log")
        try FileManager.default.moveItem(at: url, to: aside)
        log.write("three")
        XCTAssertEqual(words(url), ["three"])
        XCTAssertEqual(words(aside), ["two"])
    }

    func testPastTheLimitOneOldFileIsKeptAndNoLineIsLost() {
        let log = SessionLogFile(url: url, limit: 200)
        for n in 1...8 { log.write("line \(n)") }
        XCTAssertEqual(log.old.lastPathComponent, "session.old.log")
        let kept = words(log.old) + words(url)
        XCTAssertEqual(kept, Array((1...8).map { "line \($0)" }.suffix(kept.count)), "the newest lines, none missing between them")
        XCTAssertFalse(words(log.old).isEmpty)
        for file in [url, log.old] { XCTAssertLessThanOrEqual((try? Data(contentsOf: file))?.count ?? 0, 200) }
        XCTAssertEqual(try? FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    func testEverydayGreenroomsFileIsNeverTurnedOver() {
        XCTAssertEqual(SessionLogFile.limit(rooms: false), .max)
        XCTAssertEqual(SessionLogFile.limit(rooms: true), 5 * 1024 * 1024)
    }

    func testLinesFromManyThreadsAreAllThereAndInTimeOrder() {
        let log = SessionLogFile(url: url)
        DispatchQueue.concurrentPerform(iterations: 500) { log.write("n \($0)") }
        let written = lines(url)
        XCTAssertEqual(Set(words(url)), Set((0..<500).map { "n \($0)" }))
        XCTAssertEqual(written.map { String($0.prefix(24)) }, written.map { String($0.prefix(24)) }.sorted())
    }

    func testARoutineCutIsSaidOnceAndTroubleStartsItAgain() {
        var log = StreamReopenLog(quiet: true)
        XCTAssertTrue(log.opened("A"))
        XCTAssertTrue(log.closedHealthy())
        for _ in 0..<3 {
            XCTAssertFalse(log.opened("A"))
            XCTAssertFalse(log.closedHealthy())
        }
        XCTAssertTrue(log.trouble(), "cut and not yet back")
        XCTAssertTrue(log.opened("A"))
        XCTAssertFalse(log.trouble())
        XCTAssertTrue(log.closedHealthy())
        XCTAssertTrue(log.opened("B"), "another code is news")
        XCTAssertTrue(log.closedHealthy())
    }

    func testEverydayGreenroomSaysEveryLine() {
        var log = StreamReopenLog(quiet: false)
        for _ in 0..<3 {
            XCTAssertTrue(log.opened("A"))
            XCTAssertTrue(log.closedHealthy())
        }
    }
}
