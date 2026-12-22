import XCTest

final class LabLaneRulesTests: XCTestCase {
    func testSpeechBarsSplitTesterAndControlRoom() {
        let events = [LabEventRules.speech(device: "a", startMs: 1000, endMs: 2000), LabEventRules.speech(device: "b", startMs: 1500, endMs: 1800),
                      LabEventRules.talk(true, target: "a", at: 3000), LabEventRules.talk(false, target: "a", at: 4000),
                      LabEventRules.talk(true, target: "all", at: 5000), LabEventRules.talk(false, target: "all", at: 6000),
                      LabEventRules.talk(true, target: "b", at: 7000), LabEventRules.talk(false, target: "b", at: 8000)]
        let bars = LabLaneRules.speech(events: events, device: "a", totalMs: 10_000)
        XCTAssertEqual(bars.map(\.source), [.tester, .controlRoom, .controlRoom])
        XCTAssertEqual(bars.map(\.startMs), [1000, 3000, 5000])
        XCTAssertEqual(bars.map(\.endMs), [2000, 4000, 6000], "talk to someone else is not on this tester's lane")
        XCTAssertEqual(LabLaneRules.speech(events: events, device: nil, totalMs: 10_000).count, 5)
        XCTAssertNotNil(LabLaneRules.bar(bars, atMs: 1500))
        XCTAssertNil(LabLaneRules.bar(bars, atMs: 2500))
    }

    func testAnOpenTalkRunsToTheEnd() {
        let bars = LabLaneRules.speech(events: [LabEventRules.talk(true, target: "all", at: 9000)], device: "a", totalMs: 10_000)
        XCTAssertEqual(bars.first?.endMs, 10_000)
    }

    func testMoments() {
        let lost = LabEventRules.device(connected: false, reason: "wifi", at: 4000, device: "a")
        let ctl = LabEventRules.control(.controlStart, at: 2000, device: "a")
        let click = LabEventRules.control(.controlClick, at: 2100, device: "a", x: 0.1, y: 0.1, button: "left")
        let otherLost = LabEventRules.device(connected: false, reason: "x", at: 4500, device: "b")
        let note = ScreenroomNote(id: UUID(), atMs: 3000, text: "hesitated", markedAt: Date())
        let events = [ctl, click, lost, otherLost]
        let items = LabTimelineRules.items(events: events, notes: [note], deviceNames: ["a": "Ana", "b": "Ravi"])
        let moments = LabLaneRules.moments(items: items, events: events, device: "a")
        XCTAssertEqual(moments.map(\.kind), [.control, .note, .lost], "clicks are not moments; the other tester's loss is not shown")
        XCTAssertTrue(moments.last!.isWarning)
        XCTAssertFalse(moments.first!.isWarning)
    }

    func testPositions() {
        XCTAssertEqual(LabLaneRules.fraction(ms: 5000, totalMs: 20_000), 0.25, accuracy: 0.0001)
        XCTAssertEqual(LabLaneRules.fraction(ms: 50, totalMs: 0), 0)
        XCTAssertEqual(LabLaneRules.ms(atFraction: 0.5, totalMs: 20_000), 10_000)
        XCTAssertEqual(LabLaneRules.ms(atFraction: 7, totalMs: 20_000), 20_000)
        XCTAssertEqual(LabLaneRules.ms(atFraction: -1, totalMs: 20_000), 0)
        let m = [LabMoment(id: "1", ms: 5000, kind: .note, text: "x", symbol: "note.text"), LabMoment(id: "2", ms: 15_000, kind: .lost, text: "y", symbol: "display")]
        XCTAssertEqual(LabLaneRules.nearestMoment(m, atFraction: 0.255, totalMs: 20_000)?.id, "1")
        XCTAssertNil(LabLaneRules.nearestMoment(m, atFraction: 0.5, totalMs: 20_000))
    }

    func testTransport() {
        XCTAssertEqual(LabLaneRules.skipped(currentMs: 3000, bySeconds: -5, totalMs: 60_000), 0)
        XCTAssertEqual(LabLaneRules.skipped(currentMs: 58_000, bySeconds: 5, totalMs: 60_000), 60_000)
        XCTAssertEqual(LabLaneRules.skipped(currentMs: 10_000, bySeconds: 5, totalMs: 60_000), 15_000)
        XCTAssertEqual(LabLaneRules.speeds.map(LabLaneRules.speedTitle), ["0.5\u{00D7}", "1\u{00D7}", "1.5\u{00D7}", "2\u{00D7}"])
    }
}
