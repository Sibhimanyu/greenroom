import XCTest

/// The reactions graph on the Watch page: its shape, what is under the pointer and what is read out.
final class RoomWatchReactionTests: XCTestCase {
    private func at(_ seconds: Double, _ clap: Int, _ heart: Int = 0) -> RoomWatchReaction {
        RoomWatchReaction(seconds: seconds, counts: heart > 0 ? ["👏": clap, "❤️": heart] : ["👏": clap])
    }

    func testShapeHasSixtyToAHundredAndTwentyPointsWhateverTheLength() {
        for total in [30.0, 600, 900, 2900, 36000] {
            let shape = RoomWatchReactionRules.shape([at(0, 1), at(total - 10, 4)], total: total)
            XCTAssertTrue((60...120).contains(shape.count), "\(total)")
            XCTAssertEqual(shape.max() ?? 0, 1, accuracy: 0.0001)
            XCTAssertGreaterThanOrEqual(shape.min() ?? -1, 0)
        }
        XCTAssertEqual(RoomWatchReactionRules.shape([at(0, 1)], total: 0), [])
        XCTAssertEqual(RoomWatchReactionRules.shape([], total: 600).max(), 0)
    }

    func testAPeakSitsOverItsMoment() {
        let shape = RoomWatchReactionRules.shape([at(300, 2), at(1800, 9)], total: 2400)
        let top = shape.firstIndex(of: shape.max()!)!
        XCTAssertEqual(Double(top) / Double(shape.count), 1805.0 / 2400, accuracy: 0.02)
    }

    func testThePointerReadsWhatIsNearIt() {
        let all = [at(720, 9, 3), at(730, 1), at(2000, 4)]
        let read = RoomWatchReactionRules.at(728, in: all, total: 2900)
        XCTAssertEqual(read?.seconds, 720)
        XCTAssertEqual(read?.counts, ["👏": 10, "❤️": 3])
        XCTAssertNil(RoomWatchReactionRules.at(1500, in: all, total: 2900))
        XCTAssertEqual(RoomWatchReactionRules.ordered(read!.counts).map(\.emoji), ["👏", "❤️"])
    }

    func testTheSentenceGivesTheTotalAndTheFirstBusiestMoment() {
        XCTAssertEqual(RoomWatchReactionRules.sentence([at(60, 2), at(760, 9, 3), at(900, 12)]),
                       "26 reactions. The most at 12:40.")
        XCTAssertEqual(RoomWatchReactionRules.sentence([at(5, 1)]), "1 reaction. The most at 0:05.")
        XCTAssertEqual(RoomWatchReactionRules.sentence([]), "No reactions.")
    }

    func testTheArrowsStepThroughTheMomentsAndStopAtTheEnds() {
        let all = [at(60, 1), at(300, 1)]
        XCTAssertEqual(RoomWatchReactionRules.next(from: nil, forward: true, in: all), 60)
        XCTAssertEqual(RoomWatchReactionRules.next(from: 60, forward: true, in: all), 300)
        XCTAssertNil(RoomWatchReactionRules.next(from: 300, forward: true, in: all))
        XCTAssertEqual(RoomWatchReactionRules.next(from: 300, forward: false, in: all), 60)
    }
}
