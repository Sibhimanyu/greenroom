import XCTest

final class LabEventStoreTests: XCTestCase {
    private var dir: URL!
    private var take: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("LabEventStoreTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        take = LabTakeFiles.takeURL(name: "Take 1", in: dir)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testLiveLinesThenFinishWritesJSONAndRemovesLines() {
        let a = LabEventRules.talk(true, target: "all", at: 5)
        let b = LabEventRules.markClear(at: 9, device: "d1")
        XCTAssertTrue(LabEventStore.append(a, for: take)); XCTAssertTrue(LabEventStore.append(b, for: take))
        XCTAssertEqual(LabEventStore.load(for: take), [a, b], "a take that never finished still reads")
        LabEventStore.finish([a, b], for: take)
        XCTAssertFalse(FileManager.default.fileExists(atPath: LabTakeFiles.url(.eventsLines, for: take).path))
        XCTAssertEqual(LabEventStore.load(for: take), [a, b])
    }

    func testFinishWithNothingGivenFallsBackToTheLines() {
        let a = LabEventRules.talk(true, target: "all", at: 5)
        LabEventStore.append(a, for: take)
        XCTAssertEqual(LabEventStore.finish([], for: take), [a])
        XCTAssertEqual(LabEventStore.load(for: take), [a])
    }

    func testFinishWithNothingWritesNoFile() {
        XCTAssertEqual(LabEventStore.finish([], for: take), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: LabTakeFiles.url(.eventsJSON, for: take).path))
    }

    func testAddDerivedEventsKeepsTimeOrder() {
        let a = LabEventRules.talk(true, target: "all", at: 500)
        LabEventStore.finish([a], for: take)
        let s = LabEventRules.speech(device: "d1", startMs: 100, endMs: 300)
        XCTAssertTrue(LabEventStore.add([s], for: take))
        XCTAssertEqual(LabEventStore.load(for: take).map(\.id), [s.id, a.id])
    }
}
