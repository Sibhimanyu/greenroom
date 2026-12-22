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

    func testATalkToSomeMachinesIsOnTheirLanesOnly() {
        let events = [LabEventRules.talk(true, to: ["b", "a"], at: 1000), LabEventRules.talk(false, to: ["a", "b"], at: 2000)]
        XCTAssertEqual(events[0].payload.targets, ["a", "b"])
        for device in ["a", "b", nil] as [String?] { XCTAssertEqual(LabLaneRules.speech(events: events, device: device, totalMs: 10_000).count, 1) }
        XCTAssertEqual(LabLaneRules.speech(events: events, device: "c", totalMs: 10_000), [])
        let items = LabTimelineRules.items(events: events, notes: [], deviceNames: ["a": "Lab-01", "b": "Lab-02", "c": "Lab-03"])
        XCTAssertEqual(items.first?.text, "Started talking to Lab-01 and Lab-02")
        XCTAssertEqual(LabTimelineRules.filtered(items, device: "a").count, 2)
        XCTAssertEqual(LabTimelineRules.filtered(items, device: "c"), [])
        XCTAssertEqual(LabTimelineRules.describe(events[0], deviceNames: ["a": "Lab-01", "b": "Lab-02"]), "Started talking to everyone")
        XCTAssertEqual(LabReportCounts.of(events, device: "a").talkBacks, 1)
        XCTAssertEqual(LabReportCounts.of(events, device: "c").talkBacks, 0)
        XCTAssertEqual(LabReportCounts.of(events).talkBacks, 1)
    }

    /// Takes written before the list: "all" is everyone.
    func testAnOlderTalkToAllStillMeansEveryone() throws {
        let line = #"{"v":1,"id":"x","t":10,"kind":"talk.start","actor":"observer","payload":{"target":"all"}}"#
        let event = try JSONDecoder().decode(LabEvent.self, from: Data(line.utf8))
        XCTAssertNil(event.payload.targets)
        XCTAssertEqual(LabLaneRules.speech(events: [event], device: "c", totalMs: 100).count, 1)
        XCTAssertEqual(LabReportCounts.of([event], device: "c").talkBacks, 1)
    }

    func testAnOpenTalkRunsToTheEnd() {
        let bars = LabLaneRules.speech(events: [LabEventRules.talk(true, target: "all", at: 9000)], device: "a", totalMs: 10_000)
        XCTAssertEqual(bars.first?.endMs, 10_000)
    }

    func testMomentGroups() {
        XCTAssertEqual(LabMomentGroup.of(LabEventRules.device(connected: false, reason: "wifi", at: 1, device: "a")), .problem)
        XCTAssertEqual(LabMomentGroup.of(LabEventRules.control(.controlStart, at: 1, device: "a")), .control)
        XCTAssertEqual(LabMomentGroup.of(LabEventRules.control(.controlClick, at: 1, device: "a", x: 0, y: 0, button: "left")), .control)
        XCTAssertEqual(LabMomentGroup.of(LabEventRules.talk(true, target: "a", at: 1)), .talk)
        XCTAssertEqual(LabMomentGroup.of(LabEventRules.speech(device: "a", startMs: 1, endMs: 2)), .talk)
        let note = ScreenroomNote(id: UUID(), atMs: 3000, text: "hesitated", markedAt: Date())
        let items = LabTimelineRules.items(events: [LabEventRules.control(.controlStart, at: 2000, device: "a")], notes: [note], deviceNames: [:])
        XCTAssertEqual(items.map(\.group), [.control, .note])
    }

    func testJumpingBetweenMoments() {
        let at = [2000, 10_000, 30_000]
        func go(_ now: Int, _ forward: Bool, playing: Bool = false) -> Int? {
            LabSeekRules.neighbour(momentsMs: at, currentMs: now, forward: forward, playing: playing)
        }
        XCTAssertEqual(go(0, true), 2000)
        XCTAssertEqual(go(1000, true), 10_000, "the moment already jumped to is not found again")
        XCTAssertNil(go(29_000, true))
        XCTAssertEqual(go(9000, false), 2000)
        XCTAssertEqual(go(9800, false, playing: true), 2000, "while playing, back goes past the moment just started")
        XCTAssertEqual(go(9800, false), 10_000)
        XCTAssertNil(go(1000, false))
    }

    func testKeys() {
        func key(_ code: UInt16, _ c: String = "", shift: Bool = false, mod: Bool = false) -> LabSeekRules.Key? {
            LabSeekRules.key(code: code, characters: c, shift: shift, commandOrControlOrOption: mod)
        }
        XCTAssertEqual(key(123), .moment(forward: false))
        XCTAssertEqual(key(124), .moment(forward: true))
        XCTAssertEqual(key(124, shift: true), .skip(seconds: 1))
        XCTAssertEqual(key(49, " "), .playPause)
        XCTAssertEqual(key(38, "j"), .skip(seconds: -5))
        XCTAssertEqual(key(40, "K"), .playPause)
        XCTAssertEqual(key(37, "l"), .skip(seconds: 5))
        XCTAssertNil(key(37, "l", mod: true))
        XCTAssertNil(key(0, "a"))
    }

    func testRulerClipAndName() {
        XCTAssertEqual(LabSeekRules.rulerStepSeconds(totalMs: 60_000), 10)
        XCTAssertEqual(LabSeekRules.rulerStepSeconds(totalMs: 724_000), 120)
        XCTAssertEqual(LabSeekRules.clipRange(aroundMs: 60_000, totalMs: 100_000), 50_000...80_000)
        XCTAssertEqual(LabSeekRules.clipRange(aroundMs: 3000, totalMs: 10_000), 0...10_000)
        XCTAssertNil(LabSeekRules.clipRange(aroundMs: 0, totalMs: 0))
        XCTAssertEqual(LabRenameRules.cleaned("  Checkout \n two "), "Checkout   two")
        XCTAssertNil(LabRenameRules.cleaned("   "))
        XCTAssertEqual(LabRenameRules.cleaned(String(repeating: "a", count: 90))?.count, LabSessionRules.maxNameLength)
    }

    func testPositions() {
        XCTAssertEqual(LabLaneRules.fraction(ms: 5000, totalMs: 20_000), 0.25, accuracy: 0.0001)
        XCTAssertEqual(LabLaneRules.fraction(ms: 50, totalMs: 0), 0)
        XCTAssertEqual(LabLaneRules.ms(atFraction: 0.5, totalMs: 20_000), 10_000)
        XCTAssertEqual(LabLaneRules.ms(atFraction: 7, totalMs: 20_000), 20_000)
        XCTAssertEqual(LabLaneRules.ms(atFraction: -1, totalMs: 20_000), 0)
    }

    func testTransport() {
        XCTAssertEqual(LabLaneRules.skipped(currentMs: 3000, bySeconds: -5, totalMs: 60_000), 0)
        XCTAssertEqual(LabLaneRules.skipped(currentMs: 58_000, bySeconds: 5, totalMs: 60_000), 60_000)
        XCTAssertEqual(LabLaneRules.skipped(currentMs: 10_000, bySeconds: 5, totalMs: 60_000), 15_000)
        XCTAssertEqual(LabLaneRules.speeds.map(LabLaneRules.speedTitle), ["0.5\u{00D7}", "1\u{00D7}", "1.5\u{00D7}", "2\u{00D7}"])
    }

    func testEveryMomentCloseTogetherOrInTheFirstSecondIsReached() {
        let at = [0, 300, 800, 5000, 5020]
        var now = 0, anchor: LabMomentAnchor?
        func step(_ forward: Bool) -> Int? {
            guard let ms = LabSeekRules.neighbour(momentsMs: at, currentMs: now, anchor: anchor, forward: forward, playing: false) else { return nil }
            anchor = LabMomentAnchor(ms: ms); now = LabSeekRules.target(forMomentAt: ms)
            return ms
        }
        XCTAssertEqual((0..<6).map { _ in step(true) }, [0, 300, 800, 5000, 5020, nil])
        XCTAssertEqual((0..<5).map { _ in step(false) }, [5000, 800, 300, 0, nil])
    }

    func testAPlayheadMovedOnForgetsTheMomentJumpedTo() {
        let anchor = LabMomentAnchor(ms: 5000)
        XCTAssertTrue(anchor.holds(currentMs: 4000))
        XCTAssertTrue(anchor.holds(currentMs: 5400))
        XCTAssertFalse(anchor.holds(currentMs: 9000))
        XCTAssertFalse(anchor.holds(currentMs: 1000))
    }

    func testARenameEndsOnce() {
        var edit = LabRenameEdit()
        XCTAssertTrue(edit.finish())
        XCTAssertFalse(edit.finish(), "the focus lost after Return or Esc saves nothing")
    }
}
