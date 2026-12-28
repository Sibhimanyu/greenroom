import XCTest

/// Heatmaps per screen and trouble spots, the pure part (docs/specs/lab.md R51).
final class LabScreenShowTests: XCTestCase {
    /// Screen 1, then 2, then 1 again, then a scrolled part of 1.
    private let file = LabScreenFile(screens: [LabScreen(id: 1, stillMs: 500), LabScreen(id: 2, stillMs: 4500), LabScreen(id: 3, scrollOf: 1, stillMs: 9500)],
                                     visits: [LabScreenVisit(screen: 1, startMs: 200, endMs: 4000), LabScreenVisit(screen: 2, startMs: 4000, endMs: 6000),
                                              LabScreenVisit(screen: 1, startMs: 6000, endMs: 9000), LabScreenVisit(screen: 3, startMs: 9000, endMs: 12_000)])

    func testTheScreenUnderThePlayhead() {
        XCTAssertEqual(LabScreenShowRules.screen(atMs: 0, in: file), 1, "before the first picture")
        XCTAssertEqual(LabScreenShowRules.screen(atMs: 3999, in: file), 1)
        XCTAssertEqual(LabScreenShowRules.screen(atMs: 4000, in: file), 2)
        XCTAssertEqual(LabScreenShowRules.screen(atMs: 9000, in: file), 3)
        XCTAssertEqual(LabScreenShowRules.screen(atMs: 99_000, in: file), 3, "after the last visit")
        XCTAssertNil(LabScreenShowRules.screen(atMs: 0, in: LabScreenFile()))
    }

    func testOnlyWhatHappenedWhileTheScreenWasUp() {
        let clicks = [100, 3000, 4000, 5000, 7000, 10_000, 20_000].map { LabHeatEvent(t: $0, x: 0.5, y: 0.5) }
        XCTAssertEqual(LabScreenShowRules.events(clicks, on: 1, in: file).map(\.t), [100, 3000, 7000])
        XCTAssertEqual(LabScreenShowRules.events(clicks, on: 2, in: file).map(\.t), [4000, 5000])
        XCTAssertEqual(LabScreenShowRules.events(clicks, on: 3, in: file).map(\.t), [10_000, 20_000])
        XCTAssertEqual(LabScreenShowRules.events(clicks, on: 9, in: file), [])
    }

    func testAHeldPointerStopsWhereItsScreenDoes() {
        let held = [LabHeatEvent(t: 3500, x: 0.1, y: 0.1, durationMs: 2000), LabHeatEvent(t: 5000, x: 0.2, y: 0.2, durationMs: 500)]
        let one = LabScreenShowRules.events(held, on: 1, in: file)
        XCTAssertEqual(one.map(\.durationMs), [500])
        XCTAssertEqual(LabHeatTimeline(one).points(fromMs: 0, nowMs: 100_000).map(\.weight), [0.5])
        XCTAssertEqual(LabScreenShowRules.events(held, on: 2, in: file).map(\.durationMs), [500], "nothing carried over from screen 1")
    }

    func testCardsPutAScrolledPartAfterItsPage() {
        let cards = LabScreenShowRules.cards(file, clicksMs: [100, 3000, 4500, 7000, 10_000])
        XCTAssertEqual(cards.map(\.id), [1, 3, 2])
        XCTAssertEqual(cards.map(\.title), ["Screen 1", "Screen 1, scrolled", "Screen 2"])
        XCTAssertEqual(cards.map(\.clicks), [3, 1, 1])
        XCTAssertEqual(cards.map(\.visits), [2, 1, 1])
        XCTAssertEqual(cards.map(\.timeMs), [6800, 3000, 2000])
        XCTAssertEqual(cards[0].spoken, "Screen 1, 3 clicks, 6 seconds on screen, 2 visits")
    }

    func testTheBadgeSaysWhichScreens() {
        func badge(_ source: LabHeatmapMode, _ mode: LabPlayerHeatMode, _ scope: LabHeatScope, _ shown: Int, first: Int? = nil) -> String {
            LabScreenShowRules.badge(source: source, mode: mode, scope: scope, shown: shown, clicks: shown, firstMs: first)
        }
        XCTAssertEqual(badge(.clicks, .whole, .thisScreen, 12), "12 clicks on this screen in the whole take")
        XCTAssertEqual(badge(.clicks, .whole, .all, 1), "1 click on all screens in the whole take")
        XCTAssertEqual(badge(.clicks, .whole, .thisScreen, 0), "No clicks on this screen.")
        XCTAssertEqual(badge(.pointer, .live, .thisScreen, 2), "Pointer and 2 clicks on this screen so far")
        XCTAssertEqual(badge(.clicks, .live, .thisScreen, 0, first: 65_000), "Clicks: nothing on this screen yet. Starts at 1:05.")
        XCTAssertEqual(badge(.gaze, .whole, .thisScreen, 0), "No gaze estimate on this screen.")
    }

    func testTheExportSaysWhichScreens() {
        let cards = LabScreenShowRules.cards(file, clicksMs: [])
        let place = LabScreenShowRules.exportPlace(scope: .thisScreen, screen: 3, cards: cards)
        XCTAssertEqual(place, "Screen 1, scrolled")
        XCTAssertEqual(LabScreenShowRules.exportPlace(scope: .all, screen: nil, cards: cards), "All screens")
        XCTAssertEqual(LabHeatmapRules.caption(take: "Take 1", device: "Pixel", mode: .clicks, place: "Screen 2"), "Take 1 \u{00B7} Pixel \u{00B7} Clicks heatmap \u{00B7} Screen 2")
        XCTAssertEqual(LabHeatmapRules.exportName(take: "Take 1", device: "Pixel", mode: .clicks, place: "Screen 2"), "Take 1 Pixel Clicks heatmap Screen 2.png")
    }

    func testTroubleSpotsAreSuggestionsAmongTheMoments() {
        let troubles = [LabTrouble(kind: .longPause, startMs: 9000, endMs: 20_000, count: 0),
                        LabTrouble(kind: .repeatedClicks, startMs: 2000, endMs: 3000, count: 4)]
        let spots = LabScreenShowRules.items(troubles, device: "a") { "\($0.kind.rawValue) \($0.count)" }
        XCTAssertEqual(spots.map(\.text), ["repeatedClicks 4", "longPause 0"])
        XCTAssertTrue(spots.allSatisfy { $0.group == .trouble && $0.category == .trouble && !$0.isNote && $0.matches(.trouble) && !$0.matches(.problem) })
        let logged = [2000, 5000].map { LabTimelineItem(id: "e\($0)", ms: $0, symbol: "mic", text: "x", isNote: false) }
        let all = LabScreenShowRules.merged(logged, spots)
        XCTAssertEqual(all.map(\.id), ["e2000", spots[0].id, "e5000", spots[1].id])
        XCTAssertEqual(LabScreenShowRules.countWords(shown: all, all: all, filtered: false), "2 moments \u{00B7} 2 trouble spots")
        XCTAssertEqual(LabScreenShowRules.countWords(shown: spots, all: all, filtered: true), "2 trouble spots")
        XCTAssertEqual(LabScreenShowRules.countWords(shown: [logged[0]], all: all, filtered: true), "1 of 2 shown")
    }
}
