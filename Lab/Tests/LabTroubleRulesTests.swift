import XCTest

final class LabTroubleRulesTests: XCTestCase {
    private func click(_ t: Int, _ x: Double = 0.5, _ y: Double = 0.5, _ button: String = "left") -> LabPointerClick {
        LabPointerClick(t: t, x: x, y: y, button: button)
    }

    /// A pointer that moves every 5 s, so nothing is a pause.
    private func pointer(_ clicks: [LabPointerClick], totalMs: Int = 60_000) -> LabPointerTrack {
        var p = LabPointerTrack()
        for (i, t) in stride(from: 0, to: totalMs, by: 5000).enumerated() {
            p.t.append(t); p.x.append(i % 2 == 0 ? 0.2 : 0.3); p.y.append(0.2)
        }
        p.clicks = clicks
        return p
    }

    private func find(_ clicks: [LabPointerClick] = [], unanswered: [Int] = [], pointer track: LabPointerTrack? = nil, keys: [Int] = [],
                      speech: [(start: Int, end: Int)] = [], events: [LabEvent] = [], visits: [(screen: Int, start: Int)] = [],
                      screens: [LabScreen] = [], totalMs: Int = 60_000, inputWasOff: Bool = false) -> [LabTrouble] {
        var file = LabScreenFile(screens: screens, visits: [], unansweredClicks: unanswered)
        for (i, v) in visits.enumerated() {
            file.visits.append(LabScreenVisit(screen: v.screen, startMs: v.start, endMs: i + 1 < visits.count ? visits[i + 1].start : totalMs))
        }
        if file.screens.isEmpty { file.screens = Set(visits.map(\.screen)).sorted().map { LabScreen(id: $0, scrollOf: nil, stillMs: 0) } }
        return LabTroubleRules.find(screens: file, pointer: track ?? pointer(clicks, totalMs: totalMs), keysMs: keys, speech: speech,
                                    events: events, device: "a", totalMs: totalMs, inputWasOff: inputWasOff)
    }

    func testThreeQuickClicksNothingAnsweredAreRepeatedClicksAndNotAlsoUnanswered() {
        let clicks = [click(1000), click(1500, 0.51), click(2100, 0.5, 0.52)]
        XCTAssertEqual(find(clicks, unanswered: [1000, 1500, 2100]), [LabTrouble(kind: .repeatedClicks, startMs: 1000, endMs: 2100, count: 3)])
        XCTAssertEqual(find(clicks, unanswered: [1500, 2100]).map(\.kind), [.repeatedClicks], "at least half")
    }

    func testClicksThatDoSomethingAreNotTroubleUnlessThereAreSix() {
        let three = [click(1000), click(1200), click(1400)]
        XCTAssertEqual(find(three), [], "a triple click to select text")
        XCTAssertEqual(find([click(1000), click(1150)]), [], "a double click")
        XCTAssertEqual(find(three, unanswered: [1400]).map(\.kind), [.unansweredClick], "one of three unanswered is no burst")
        let six = (0..<6).map { click(1000 + $0 * 300) }
        XCTAssertEqual(find(six), [LabTrouble(kind: .repeatedClicks, startMs: 1000, endMs: 2500, count: 6)])
    }

    func testSlowOrFarApartOrRightClicksAreNotABurst() {
        XCTAssertEqual(find([click(1000), click(1800), click(2600)]), [])
        XCTAssertEqual(find([click(1000), click(1300, 0.6), click(1600, 0.7)]), [])
        XCTAssertEqual(find([click(1000), click(1300, 0.524), click(1600, 0.548)]), [], "each near the last, the ends too far apart")
        XCTAssertEqual(find((0..<6).map { click(1000 + $0 * 300, 0.5, 0.5, "right") }), [])
    }

    func testAnUnansweredClickIsOneUnlessTypingFollows() {
        XCTAssertEqual(find([click(1000)], unanswered: [1000]), [LabTrouble(kind: .unansweredClick, startMs: 1000, endMs: 1000, count: 1)])
        XCTAssertEqual(find([click(1000)], unanswered: [1000], keys: [3500]), [], "a text field")
        XCTAssertEqual(find([click(1000)], unanswered: [1000], keys: [4500]).count, 1)
        XCTAssertEqual(find([click(1000)]), [])
    }

    func testCloseUnansweredClicksAreMerged() {
        let found = find([click(1000), click(3000, 0.8), click(20_000)], unanswered: [1000, 3000, 20_000])
        XCTAssertEqual(found, [LabTrouble(kind: .unansweredClick, startMs: 1000, endMs: 3000, count: 2),
                               LabTrouble(kind: .unansweredClick, startMs: 20_000, endMs: 20_000, count: 1)])
    }

    func testTwentySecondsOfNothingIsAPause() {
        let still = LabPointerTrack(t: [0, 1000, 10_000, 36_000], x: [0.1, 0.5, 0.5, 0.6], y: [0.1, 0.5, 0.5, 0.5])
        let found = find(pointer: still, totalMs: 40_000)
        XCTAssertEqual(found, [LabTrouble(kind: .longPause, startMs: 1000, endMs: 36_000, count: 0)], "a position logged again is no movement")
        XCTAssertEqual(find(pointer: still, keys: [18_000], totalMs: 40_000), [], "a key")
        XCTAssertEqual(find(pointer: still, speech: [(5000, 30_000)], totalMs: 40_000), [], "the tester talking")
        XCTAssertEqual(find(pointer: still, visits: [(1, 0), (2, 18_000)], totalMs: 40_000), [], "the screen changed")
        var clicked = still
        clicked.clicks = [click(18_000)]
        XCTAssertEqual(find(pointer: clicked, totalMs: 40_000), [])
        XCTAssertEqual(find(pointer: LabPointerTrack(t: [0], x: [0.5], y: [0.5]), totalMs: 25_000).map(\.endMs), [25_000], "to the end")
    }

    func testBackAndForthNeedsFourVisitsWithinAMinuteAndIsSaidOnce() {
        func pages(_ found: [LabTrouble]) -> [LabTrouble] { found.filter { $0.kind == .backAndForth } }
        XCTAssertEqual(pages(find(visits: [(1, 0), (2, 5000), (1, 10_000)])), [], "there and back is normal")
        let four = pages(find(visits: [(1, 0), (2, 5000), (1, 10_000), (2, 15_000), (3, 30_000)]))
        XCTAssertEqual(four, [LabTrouble(kind: .backAndForth, startMs: 5000, endMs: 15_000, count: 4)])
        let long = pages(find(visits: (0..<9).map { (1 + $0 % 2, $0 * 8000) }, totalMs: 80_000))
        XCTAssertEqual(long.map(\.count), [9])
        XCTAssertEqual(pages(find(visits: [(1, 0), (2, 40_000), (1, 80_000), (2, 120_000)], totalMs: 130_000)), [], "too slow")
    }

    func testBackAndForthSkipsBriefVisitsAndSeesPagesNotScrolledParts() {
        let brief = find(visits: [(1, 0), (2, 5000), (3, 5500), (1, 6000), (2, 10_000), (3, 10_400), (1, 11_000)])
        XCTAssertEqual(brief.filter { $0.kind == .backAndForth }, [], "nothing but page 1 for a second or more")
        let parts = [LabScreen(id: 1, scrollOf: nil, stillMs: 0), LabScreen(id: 2, scrollOf: 1, stillMs: 0)]
        XCTAssertEqual(find(visits: [(1, 0), (2, 5000), (1, 10_000), (2, 15_000)], screens: parts), [], "scrolling one page")
    }

    func testWhatOverlapsControlIsDropped() {
        let events = [LabEventRules.control(.controlStart, at: 900, device: "a"), LabEventRules.control(.controlEnd, at: 5000, device: "a")]
        XCTAssertEqual(find([click(1000)], unanswered: [1000], events: events), [])
        XCTAssertEqual(find([click(6000)], unanswered: [6000], events: events).count, 1)
        let others = [LabEventRules.control(.controlStart, at: 900, device: "b")]
        XCTAssertEqual(find([click(1000)], unanswered: [1000], events: others).count, 1, "another machine's")
        let open = [LabEventRules.control(.controlStart, at: 900, device: "a")]
        XCTAssertEqual(find([click(50_000)], unanswered: [50_000], events: open), [], "never ended")
    }

    func testAPauseWhileTalkingToTheTesterIsDroppedButClicksAreNot() {
        let still = LabPointerTrack(t: [1000, 36_000], x: [0.1, 0.5], y: [0.1, 0.5], clicks: [click(36_000)])
        for talk in [[LabEventRules.talk(true, target: "a", at: 5000), LabEventRules.talk(false, target: "a", at: 9000)],
                     [LabEventRules.talk(true, target: LabEventRules.allTarget, at: 5000)],
                     [LabEventRules.talk(true, to: ["a", "c"], at: 5000), LabEventRules.talkDropped("a", at: 9000)]] {
            XCTAssertEqual(find(unanswered: [36_000], pointer: still, events: talk, totalMs: 40_000).map(\.kind), [.unansweredClick])
        }
        let elsewhere = [LabEventRules.talk(true, to: ["b", "c"], at: 5000)]
        XCTAssertEqual(find(pointer: still, events: elsewhere, totalMs: 40_000).map(\.kind), [.longPause])
    }

    func testWithoutInputOnlyBackAndForthCanBeTold() {
        let visits = [(screen: 1, start: 0), (screen: 2, start: 5000), (screen: 1, start: 10_000), (screen: 2, start: 15_000)]
        XCTAssertEqual(find([click(1000)], unanswered: [1000], visits: visits, inputWasOff: true).map(\.kind), [.backAndForth])
        XCTAssertEqual(find(pointer: LabPointerTrack(), visits: visits).map(\.kind), [.backAndForth])
        let none = LabTroubleRules.find(screens: nil, pointer: nil, keysMs: [], speech: [], events: [], device: nil, totalMs: 60_000, inputWasOff: false)
        XCTAssertEqual(none, [])
    }

    func testInTimeOrderAndInPlainWords() {
        let found = find([click(30_000), click(1000)], unanswered: [30_000, 1000])
        XCTAssertEqual(found.map(\.startMs), [1000, 30_000])
        func words(_ kind: LabTroubleKind, _ count: Int, _ length: Int = 0) -> String {
            LabTroubleRules.words(LabTrouble(kind: kind, startMs: 0, endMs: length, count: count))
        }
        XCTAssertEqual(words(.repeatedClicks, 5), "Clicked 5 times in the same place")
        XCTAssertEqual(words(.unansweredClick, 1), "Clicked, and nothing changed")
        XCTAssertEqual(words(.unansweredClick, 2), "Clicked 2 times, and nothing changed")
        XCTAssertEqual(words(.longPause, 0, 34_500), "Nothing happened for 34 s")
        XCTAssertEqual(words(.backAndForth, 4), "Went back and forth between two screens 4 times")
    }
}
