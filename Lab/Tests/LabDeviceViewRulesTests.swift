import XCTest

final class LabDeviceViewRulesTests: XCTestCase {
    func testLastSeenWords() {
        let now = 1_000_000.0
        XCTAssertEqual(LabDeviceViewRules.lastSeenWords(lastSeen: nil, now: now), "never seen")
        XCTAssertEqual(LabDeviceViewRules.lastSeenWords(lastSeen: now - 10, now: now), "last seen just now")
        XCTAssertEqual(LabDeviceViewRules.lastSeenWords(lastSeen: now - 5 * 60, now: now), "last seen 5 min ago")
        XCTAssertEqual(LabDeviceViewRules.lastSeenWords(lastSeen: now - 2 * 3600 - 100, now: now), "last seen 2 h ago")
        XCTAssertEqual(LabDeviceViewRules.lastSeenWords(lastSeen: now - 30 * 3600, now: now), "last seen yesterday")
        XCTAssertEqual(LabDeviceViewRules.lastSeenWords(lastSeen: now - 3 * 86400, now: now), "last seen 3 days ago")
        XCTAssertEqual(LabDeviceViewRules.lastSeenWords(lastSeen: now + 100, now: now), "last seen just now", "a clock slip never reads negative")
    }

    func testChips() {
        XCTAssertEqual(LabDeviceViewRules.chip(link: .connected, lastSeen: 5, now: 99).dot, .connected)
        XCTAssertNil(LabDeviceViewRules.chip(link: .connected, lastSeen: 5, now: 99).detail)
        XCTAssertEqual(LabDeviceViewRules.chip(link: .ready, lastSeen: nil, now: 99).title, "Ready")
        let off = LabDeviceViewRules.chip(link: .notConnected, lastSeen: 0, now: 7300)
        XCTAssertEqual(off.dot, .hollow)
        XCTAssertEqual(off.title, "Not connected")
        XCTAssertEqual(off.detail, "last seen 2 h ago")
        XCTAssertEqual(LabDeviceViewRules.spoken(name: "Lab-07", chip: off), "Lab-07, Not connected, last seen 2 h ago")
        XCTAssertEqual(LabDeviceViewRules.spoken(name: "Ana", chip: LabDeviceViewRules.chip(link: .connected, lastSeen: nil, now: 0)), "Ana, Connected")
    }

    func testBadge() {
        XCTAssertNil(LabDeviceViewRules.nearbyBadge(count: 0))
        XCTAssertEqual(LabDeviceViewRules.nearbyBadge(count: 2), 2)
    }

    func testRename() {
        XCTAssertNotNil(LabDeviceViewRules.renameBlockReason("  ", others: []))
        XCTAssertNotNil(LabDeviceViewRules.renameBlockReason("Lab-04", others: ["lab-04"]))
        XCTAssertNotNil(LabDeviceViewRules.renameBlockReason(String(repeating: "x", count: 41), others: []))
        XCTAssertNil(LabDeviceViewRules.renameBlockReason("Lab-05", others: ["Lab-04"]))
    }

    func testTesterLabelsAndDefaultName() {
        XCTAssertEqual(LabDeviceViewRules.defaultTesterLabel(index: 0), "Tester 1")
        XCTAssertEqual(LabDeviceViewRules.testerLabel(typed: nil, index: 1), "Tester 2")
        XCTAssertEqual(LabDeviceViewRules.testerLabel(typed: "   ", index: 2), "Tester 3")
        XCTAssertEqual(LabDeviceViewRules.testerLabel(typed: " Ana ", index: 0), "Ana")
        XCTAssertEqual(LabDeviceViewRules.testerLabel(typed: String(repeating: "a", count: 40), index: 0).count, 24)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let date = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 10, minute: 30))!
        XCTAssertEqual(LabDeviceViewRules.defaultSessionName(now: date, calendar: cal), "Session, 22 Dec, 10:30")
    }

    func testFifthDeviceSaysWhy() {
        XCTAssertNil(LabDeviceViewRules.pickReason(id: "e", selected: ["a", "b", "c"]))
        XCTAssertNotNil(LabDeviceViewRules.pickReason(id: "e", selected: ["a", "b", "c", "d"]))
        XCTAssertNil(LabDeviceViewRules.pickReason(id: "a", selected: ["a", "b", "c", "d"]), "an already picked one can be un-picked")
    }

    func testMovingTasks() {
        XCTAssertEqual(LabTaskListRules.moved(["a", "b", "c"], index: 1, by: -1), ["b", "a", "c"])
        XCTAssertEqual(LabTaskListRules.moved(["a", "b", "c"], index: 1, by: 1), ["a", "c", "b"])
        XCTAssertNil(LabTaskListRules.moved(["a", "b"], index: 0, by: -1))
        XCTAssertNil(LabTaskListRules.moved(["a", "b"], index: 1, by: 1))
        XCTAssertNil(LabTaskListRules.moved(["a", "b"], index: 5, by: 1))
        XCTAssertNotNil(LabTaskListRules.moveBlockReason(count: 2, index: 0, delta: -1))
        XCTAssertNil(LabTaskListRules.moveBlockReason(count: 2, index: 1, delta: -1))
        XCTAssertNotNil(LabTaskListRules.moveBlockReason(count: 2, index: -1, delta: 1))
    }

    func testDraggingATask() {
        XCTAssertEqual(LabTaskListRules.moved(["a", "b", "c", "d"], from: 0, to: 2), ["b", "c", "a", "d"])
        XCTAssertEqual(LabTaskListRules.moved(["a", "b", "c", "d"], from: 3, to: 0), ["d", "a", "b", "c"])
        XCTAssertEqual(LabTaskListRules.moved(["a", "b"], from: 1, to: 1), ["a", "b"])
        XCTAssertEqual(LabTaskListRules.moved(["a", "b"], from: 5, to: 0), ["a", "b"])
    }

    func testGazeNeedsTheCamera() {
        XCTAssertNotNil(LabSessionRules.gazeBlockReason(recordCamera: false))
        XCTAssertNil(LabSessionRules.gazeBlockReason(recordCamera: true))
        var draft = LabSessionDraft(); draft.name = "x"; draft.deviceIDs = ["a"]
        draft.recordCamera = false; draft.calibrateGaze = true
        let f = LabSessionRules.file(for: draft, devices: [LabPairedDevice(id: "a", name: "A", pairedAt: 0)], created: Date())
        XCTAssertFalse(f.calibrateGaze, "gaze is read from the recorded camera: with it off, the option is off")
    }

    func testSessionFileCarriesLabelsInstructionsAndOptions() {
        let devices = [LabPairedDevice(id: "a", name: "Ana's MacBook", pairedAt: 0), LabPairedDevice(id: "b", name: "Lab-04", pairedAt: 0)]
        var draft = LabSessionDraft()
        draft.name = "Refunds"; draft.deviceIDs = ["b", "a"]
        draft.testerLabels = ["a": " Ana "]
        draft.taskLines = ["Sign in", "", "Find refund"]
        draft.taskInstructions = ["Use the test account", "x", ""]
        draft.recordCamera = false; draft.calibrateGaze = true
        let file = LabSessionRules.file(for: draft, devices: devices, created: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(file.testerLabels, ["Tester 1", "Ana"], "in the order picked; blank falls back to the position")
        XCTAssertEqual(file.tasks.map(\.title), ["Sign in", "Find refund"])
        XCTAssertEqual(file.tasks.map(\.instruction), ["Use the test account", nil])
        XCTAssertFalse(file.recordCamera)
        XCTAssertFalse(file.calibrateGaze, "gaze needs the camera")
    }

    func testAnOldSessionFileStillDecodes() throws {
        let json = #"{"version":1,"name":"Old","createdAt":"2026-12-01T10:00:00Z","devices":[{"id":"a","name":"Mac"}],"tasks":[{"id":"t1","title":"One"}]}"#
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let file = try d.decode(LabSessionFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.testerLabels, ["Tester 1"])
        XCTAssertTrue(file.recordCamera)
        XCTAssertFalse(file.calibrateGaze)
        XCTAssertNil(file.tasks[0].instruction)
    }
}
