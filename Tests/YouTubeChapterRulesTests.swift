import XCTest

/// The chapter list in the YouTube description: only valid lists (YouTube shows no chapters if any rule fails).
final class YouTubeChapterRulesTests: XCTestCase {

    private func q(_ t: Double, _ text: String = "How do I start?", asker: String = "") -> YouTubeChapterMarker {
        YouTubeChapterMarker(time: t, kind: .question, text: text, asker: asker)
    }
    private func clip(_ t: Double) -> YouTubeChapterMarker {
        YouTubeChapterMarker(time: t, kind: .clip, text: "", asker: "")
    }
    private func lines(_ markers: [YouTubeChapterMarker], duration: Double = 600) -> [String] {
        YouTubeChapterRules.descriptionBlock(markers: markers, duration: duration)
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    func testFewerThanThreeLinesGivesNothing() {
        XCTAssertEqual(YouTubeChapterRules.descriptionBlock(markers: [], duration: 600), "")
        XCTAssertEqual(YouTubeChapterRules.descriptionBlock(markers: [q(30)], duration: 600), "")
        XCTAssertEqual(lines([q(30), clip(90)]).count, 3)
    }

    func testFirstLineIsZeroIntro() {
        XCTAssertEqual(lines([q(30), clip(90)]).first, "0:00 Intro")
    }

    func testMarkersCloserThanTenSecondsToThePreviousAreDropped() {
        let out = lines([q(30), clip(35), q(40, "Second?"), clip(100)])
        XCTAssertEqual(out, ["0:00 Intro", "0:30 Q: How do I start?", "0:40 Q: Second?", "1:40 Clip"])
    }

    func testFirstMarkerTooCloseToZeroIsDropped() {
        XCTAssertEqual(lines([clip(5), q(30), clip(90)]),
                       ["0:00 Intro", "0:30 Q: How do I start?", "1:30 Clip"])
    }

    func testMarkersWithinTenSecondsOfTheEndAreDropped() {
        let out = lines([q(30), clip(90), clip(595)], duration: 600)
        XCTAssertEqual(out.count, 3)
        XCTAssertFalse(out.contains { $0.hasPrefix("9:55") })
    }

    func testSortedAscendingAndQuestionBeforeClipOnATie() {
        let out = lines([clip(120), clip(60), q(60, "Tie?"), q(200, "Late?")])
        XCTAssertEqual(out, ["0:00 Intro", "1:00 Q: Tie?", "2:00 Clip", "3:20 Q: Late?"])
    }

    func testTimesOverAnHourUseHoursEverywhere() {
        let out = lines([q(30), clip(3700)], duration: 4000)
        XCTAssertEqual(out, ["0:00:00 Intro", "0:00:30 Q: How do I start?", "1:01:40 Clip"])
    }

    func testAskerGoesInBracketsAndTextIsCleaned() {
        let out = lines([q(30, "  What <is>\n a   mouse?  ", asker: "Sam"), clip(90)])
        XCTAssertEqual(out[1], "0:30 Q: What is a mouse? (Sam)")
    }

    func testLongTitlesAreCappedWithAnEllipsis() {
        let out = lines([q(30, String(repeating: "word ", count: 60), asker: "Sam"), clip(90)])
        let title = String(out[1].dropFirst("0:30 ".count))
        XCTAssertLessThanOrEqual(title.count, 90)
        XCTAssertTrue(title.hasSuffix("\u{2026}"))
    }

    func testTheBlockStaysUnderTheDescriptionBudget() {
        let many = (1...400).map { q(Double($0) * 20, String(repeating: "x", count: 80)) }
        let block = YouTubeChapterRules.descriptionBlock(markers: many, duration: 9000, budget: 1000)
        XCTAssertFalse(block.isEmpty)
        XCTAssertLessThanOrEqual(block.count, 1000)
        XCTAssertGreaterThanOrEqual(block.split(separator: "\n").count, 3)
    }

    func testABudgetTooSmallForThreeLinesGivesNothing() {
        XCTAssertEqual(YouTubeChapterRules.descriptionBlock(markers: [q(30), clip(90)], duration: 600, budget: 20), "")
    }

    func testFullDescriptionNeverPassesTheLimit() {
        let base = String(repeating: "a", count: 4950)
        let full = YouTubeChapterRules.description(base: base, markers: [q(30), clip(90)], duration: 600)
        XCTAssertLessThanOrEqual(full.count, 5000)
        XCTAssertEqual(full, base, "no room: the plain description, no half list")
    }

    func testDescriptionAddsAHeadedBlockAfterABlankLine() {
        let full = YouTubeChapterRules.description(base: "Recorded.", markers: [q(30), clip(90)], duration: 600)
        XCTAssertEqual(full, "Recorded.\n\nChapters\n0:00 Intro\n0:30 Q: How do I start?\n1:30 Clip")
        XCTAssertEqual(YouTubeChapterRules.description(base: "Recorded.", markers: [], duration: 600), "Recorded.")
    }

    func testNoDurationMeansNoChapters() {
        XCTAssertEqual(YouTubeChapterRules.descriptionBlock(markers: [q(30), clip(90)], duration: 0), "")
    }
}
