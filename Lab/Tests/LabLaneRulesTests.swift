import XCTest

final class LabLaneRulesTests: XCTestCase {
    private func task(_ start: Bool, _ id: String, _ title: String, _ t: Int, outcome: LabTaskOutcome? = nil) -> LabEvent {
        LabEventRules.task(start, task: LabTask(id: id, title: title), at: t, outcome: outcome)
    }

    func testTaskBlocks() {
        let events = [task(true, "t1", "Sign in", 1000), task(false, "t1", "Sign in", 5000),
                      task(true, "t2", "Find refund", 6000), task(false, "t2", "Find refund", 9000, outcome: .failed),
                      task(true, "t3", "Request", 9500)]
        let blocks = LabLaneRules.tasks(events: events, totalMs: 20_000)
        XCTAssertEqual(blocks.map(\.title), ["Sign in", "Find refund", "Request"])
        XCTAssertEqual(blocks.map(\.startMs), [1000, 6000, 9500])
        XCTAssertEqual(blocks.map(\.endMs), [5000, 9000, 20_000], "a task with no end runs to the end of the take")
        XCTAssertEqual(blocks.map(\.outcome), [nil, .failed, nil])
        XCTAssertEqual(LabLaneRules.block(blocks, atMs: 7000)?.title, "Find refund")
        XCTAssertNil(LabLaneRules.block(blocks, atMs: 5500))
        XCTAssertTrue(LabLaneRules.blockDetail(blocks[1]).contains("Failed"))
        XCTAssertFalse(LabLaneRules.blockDetail(blocks[0]).contains("Failed"))
    }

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
