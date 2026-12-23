import XCTest

final class LabEventRulesTests: XCTestCase {
    private let stroke = LabMarkRecord(tool: "arrow", color: "#FF0000", points: [[0.1, 0.2], [0.5, 0.6]])

    func testEveryKindRoundTripsThroughTheJSONList() {
        var events: [LabEvent] = [
            LabEventRules.mark(.markBegin, at: 10, device: "d1", stroke: stroke),
            LabEventRules.mark(.markEnd, at: 20, device: "d1", stroke: stroke),
            LabEventRules.markErase(at: 30, device: "d1", remaining: [stroke]),
            LabEventRules.markClear(at: 40, device: "d1"),
            LabEventRules.talk(true, target: "d1", at: 50), LabEventRules.talk(false, target: "d1", at: 60),
            LabEventRules.speech(device: "d1", startMs: 70, endMs: 900),
            LabEventRules.control(.controlStart, at: 80, device: "d1"),
            LabEventRules.control(.controlClick, at: 90, device: "d1", x: 0.2, y: 0.3, button: "left"),
            LabEventRules.control(.controlEnd, at: 95, device: "d1"),
            LabEventRules.make(.networkProfile, at: 100, device: "d1"),
            LabEventRules.volume(level: 0.5, muted: true, at: 110, device: "d1"), LabEventRules.brightness(level: 0.7, at: 120, device: "d1"), LabEventRules.bluetooth(on: false, at: 125, device: "d1"),
            LabEventRules.note(id: "n1", at: 130),
            LabEventRules.device(connected: true, reason: nil, at: 140, device: "d1"),
            LabEventRules.device(connected: false, reason: "cable", at: 150, device: "d1"),
            LabEventRules.gazeCalibration(device: "d1", x: 0.1, y: 0.9, startMs: 160, endMs: 1660),
            LabEventRules.pointer(.pointerOn, at: 170, device: "d1"), LabEventRules.pointer(.pointerClick, at: 180, device: "d1", x: 0.5, y: 0.5),
            LabEventRules.pointer(.pointerOff, at: 190, device: "d1"),
            LabEventRules.gaze(.gazeStart, at: 200, device: "d1"), LabEventRules.gaze(.gazeDone, at: 210, device: "d1", reason: "good"),
            LabEventRules.gaze(.gazeFailed, at: 220, device: "d1", reason: "skipped"),
        ]
        // The kinds that are only a word or two.
        let made = Set(events.map(\.kind))
        events += LabEventKind.allCases.filter { !made.contains($0) }.map { LabEventRules.simple($0, at: 200, device: "d1", detail: "x") }
        XCTAssertEqual(Set(events.map(\.kind)), Set(LabEventKind.allCases), "every kind is exercised")
        let data = try! XCTUnwrap(LabEventRules.encodeList(events))
        XCTAssertEqual(LabEventRules.decodeList(data), LabEventRules.sorted(events))
    }

    func testATakeFromBeforeNetworkShapingWasRemovedStillDecodes() {
        let old = #"[{"v":1,"id":"e1","t":100,"kind":"network.profile","device":"d1","actor":"observer","payload":{"preset":"slow3G","values":{"downKbps":400,"upKbps":400,"delayMs":400,"jitterMs":50,"lossPercent":0.5}}}]"#
        let events = LabEventRules.decodeList(Data(old.utf8))
        XCTAssertEqual(events?.map(\.kind), [.networkProfile])
        XCTAssertEqual(events?.first?.device, "d1")
        let item = LabTimelineRules.describe(try! XCTUnwrap(events?.first), deviceNames: ["d1": "Lab Mac"])
        XCTAssertEqual(item, "Lab Mac: network changed (an older take)")
    }

    /// Takes from before tasks were removed still open: their `task.*` lines are left out, everything else stays.
    func testATakeWithTaskEventsStillOpens() {
        let list = #"[{"v":1,"id":"a","t":10,"kind":"task.start","actor":"observer","payload":{"taskID":"t1","title":"Pay"}},{"v":1,"id":"b","t":20,"kind":"mark.clear","device":"d1","actor":"observer","payload":{}},{"v":1,"id":"c","t":30,"kind":"task.end","actor":"observer","payload":{"taskID":"t1","outcome":"failed"}}]"#
        XCTAssertEqual(LabEventRules.decodeList(Data(list.utf8))?.map(\.id), ["b"])
        let lines = #"{"v":1,"id":"a","t":10,"kind":"task.start","actor":"observer","payload":{}}"# + "\n"
            + #"{"v":1,"id":"b","t":20,"kind":"mark.clear","device":"d1","actor":"observer","payload":{}}"# + "\n"
        XCTAssertEqual(LabEventRules.parseLines(Data(lines.utf8)).map(\.id), ["b"])
    }

    func testActorsFollowWhoDidIt() {
        XCTAssertEqual(LabEventRules.actor(for: .testerSpeech), .tester)
        XCTAssertEqual(LabEventRules.actor(for: .deviceLost), .tester)
        XCTAssertEqual(LabEventRules.actor(for: .markEnd), .observer)
        XCTAssertEqual(LabEventRules.actor(for: .talkStart), .observer)
    }

    func testParseLinesSkipsAHalfWrittenLine() throws {
        let a = LabEventRules.talk(true, target: LabEventRules.allTarget, at: 5)
        let b = LabEventRules.markClear(at: 9, device: "d1")
        var data = Data()
        for e in [a, b] { data.append(try XCTUnwrap(LabEventRules.jsonLine(e))); data.append(0x0A) }
        data.append(Data("{\"v\":1,\"id\":\"x\",\"t\":".utf8))
        XCTAssertEqual(LabEventRules.parseLines(data), [a, b])
    }

    func testSortedKeepsInsertionOrderForEqualTimes() {
        let a = LabEventRules.make(.talkStart, at: 10, id: "a")
        let b = LabEventRules.make(.talkEnd, at: 10, id: "b")
        let c = LabEventRules.make(.note, at: 5, id: "c")
        XCTAssertEqual(LabEventRules.sorted([a, b, c]).map(\.id), ["c", "a", "b"])
    }

    func testForDeviceKeepsOwnAndGlobalEvents() {
        let mine = LabEventRules.markClear(at: 1, device: "d1")
        let other = LabEventRules.markClear(at: 2, device: "d2")
        let global = LabEventRules.talk(true, target: "all", at: 3)
        XCTAssertEqual(LabEventRules.forDevice([mine, other, global], device: "d1").map(\.id), [mine.id, global.id].filter { _ in true })
    }
}
