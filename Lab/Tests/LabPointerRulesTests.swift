import XCTest

final class LabPointerRulesTests: XCTestCase {
    private var dir: URL!
    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("LabPointerRulesTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testAtMostTenPositionsASecond() {
        var last: Int?
        var kept: [Int] = []
        for ms in stride(from: 0, to: 1000, by: 16) where LabPointerRules.shouldKeep(lastKeptMs: last, atMs: ms) { last = ms; kept.append(ms) }
        XCTAssertLessThanOrEqual(kept.count, 10)
        XCTAssertGreaterThanOrEqual(kept.count, 9)
        XCTAssertTrue(zip(kept, kept.dropFirst()).allSatisfy { $1 - $0 >= 100 })
        XCTAssertTrue(LabPointerRules.shouldKeep(lastKeptMs: nil, atMs: 0))
        XCTAssertFalse(LabPointerRules.shouldKeep(lastKeptMs: 1000, atMs: 1099))
        XCTAssertTrue(LabPointerRules.shouldKeep(lastKeptMs: 1000, atMs: 1100))
    }

    func testTheFinalFileIsParallelArraysAndRoundTrips() throws {
        let track = LabPointerTrack(t: [0, 120, 250], x: [0.1, 0.25, 0.5], y: [0.9, 0.5, 0.25],
                                    clicks: [LabPointerClick(t: 200, x: 0.25, y: 0.5, button: "right")])
        let data = try XCTUnwrap(LabPointerRules.encode(track))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["t"] as? [Int], [0, 120, 250])
        XCTAssertEqual((object["clicks"] as? [String: Any])?["button"] as? [String], ["right"])
        XCTAssertEqual(LabPointerRules.decode(data), track)
    }

    func testLiveLinesParseBackAndATornLastLineIsSkipped() {
        var data = Data()
        data.append(LabPointerRules.line(position: 100, x: 0.5, y: 0.5)!)
        data.append(LabPointerRules.line(click: LabPointerClick(t: 150, x: 0.2, y: 0.3, button: "middle"))!)
        data.append(LabPointerRules.line(position: 220, x: 0.6, y: 0.4)!)
        data.append(Data(#"{"k":"m","t":3"#.utf8))      // the crash
        let track = LabPointerRules.parseLines(data)
        XCTAssertEqual(track.t, [100, 220])
        XCTAssertEqual(track.clicks, [LabPointerClick(t: 150, x: 0.2, y: 0.3, button: "middle")])
    }

    func testValuesAreClampedAndRounded() {
        XCTAssertEqual(LabPointerRules.rounded(1.4), 1)
        XCTAssertEqual(LabPointerRules.rounded(-3), 0)
        XCTAssertEqual(LabPointerRules.rounded(0.123456), 0.1235)
    }

    func testTheStoreAppendsFinishesAndLoads() throws {
        let take = LabTakeFiles.takeURL(name: "Take 1", in: dir)
        LabPointerStore.append(LabPointerRules.line(position: 0, x: 0.1, y: 0.1)!, device: "Pixel", for: take)
        LabPointerStore.append(LabPointerRules.line(position: 120, x: 0.2, y: 0.2)!, device: "Pixel", for: take)
        XCTAssertEqual(LabPointerStore.load(device: "Pixel", for: take)?.t, [0, 120], "a take that never finished still reads")
        let finished = LabPointerStore.finish(nil, device: "Pixel", for: take)
        XCTAssertEqual(finished.t, [0, 120])
        XCTAssertFalse(FileManager.default.fileExists(atPath: LabTakeFiles.pointerURL(device: "Pixel", for: take, live: true).path))
        XCTAssertEqual(LabPointerStore.load(device: "Pixel", for: take)?.x, [0.1, 0.2])
        XCTAssertNil(LabPointerStore.load(device: "Nobody", for: take))
    }

    func testNothingRecordedWritesNothing() {
        let take = LabTakeFiles.takeURL(name: "Take 2", in: dir)
        LabPointerStore.finish(LabPointerTrack(), device: "Pixel", for: take)
        XCTAssertFalse(FileManager.default.fileExists(atPath: LabTakeFiles.pointerURL(device: "Pixel", for: take).path))
    }

    func testFileNamesAndRecoveryDiscovery() {
        let take = LabTakeFiles.takeURL(name: "Take 3", in: dir)
        XCTAssertEqual(LabTakeFiles.pointerURL(device: "Pixel", for: take).lastPathComponent, "Take 3.Pixel.pointer.json")
        XCTAssertEqual(LabTakeFiles.pointerURL(device: "Pixel", for: take, live: true).lastPathComponent, "Take 3.Pixel.pointer.jsonl")
        XCTAssertEqual(LabTakeFiles.gazeURL(device: "Pixel", for: take).lastPathComponent, "Take 3.Pixel.gaze.json")
        let names = ["Take 3.Pixel.pointer.jsonl", "Take 3.Mac.pointer.jsonl", "Take 3.Mac.pointer.json", "Take 30.Tab.pointer.jsonl", "Take 3.lab.jsonl"]
        XCTAssertEqual(LabTakeRules.pointerDevicesToFinish(takeName: "Take 3", inFolderNames: names), ["Pixel"], "finished ones and other takes are left alone")
    }

    func testRecoveryFinishesAPointerFile() {
        var facts = LabRecoveryFacts()
        XCTAssertTrue(LabRecoveryRules.steps(facts).isEmpty)
        facts.pointerToFinish = ["Pixel"]
        XCTAssertEqual(LabRecoveryRules.steps(facts), [.finishPointer(device: "Pixel")])
    }

    // MARK: What the recorder keeps (LabRecorder.input hands every event to this)

    func testASamplerKeepsTenAHertzAndEveryClickWithItsButtonAndFeedsTheStore() throws {
        var sampler = LabPointerSampler()
        for (ms, x) in [(0, 0.1), (30, 0.12), (120, 0.2), (150, 0.21), (250, 0.4)] { sampler.move(atMs: ms, x: x, y: 0.5) }
        sampler.click(atMs: 200, x: 0.2, y: 0.5, button: "right")
        sampler.click(atMs: 260, x: 0.4, y: 0.5, button: nil)
        sampler.move(atMs: 300, x: .nan, y: 0.5)
        XCTAssertEqual(sampler.track.t, [0, 120, 250])
        XCTAssertEqual(sampler.track.clicks.map(\.button), ["right", "left"])
        let take = LabTakeFiles.takeURL(name: "Take 1", in: dir)
        LabPointerStore.append(sampler.takePending(), device: "Pixel", for: take)
        XCTAssertTrue(sampler.takePending().isEmpty, "each line is appended once")
        XCTAssertEqual(LabPointerStore.load(device: "Pixel", for: take)?.t, [0, 120, 250])
        LabPointerStore.finish(sampler.track, device: "Pixel", for: take)
        XCTAssertEqual(LabPointerStore.load(device: "Pixel", for: take), sampler.track)
    }
}
