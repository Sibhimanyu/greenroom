import XCTest

final class RoomUploadRulesTests: XCTestCase {
    private typealias R = RoomUploadRules
    private let now = Date(timeIntervalSince1970: 10_000)
    private let opened = Date(timeIntervalSince1970: 9_000)

    private func fact(_ id: String, _ state: R.Fact.State, _ fraction: Double = 0, reason: String? = nil,
                      ago: TimeInterval? = nil) -> R.Fact {
        R.Fact(id: id, title: "Design weekly - 2026-12-28 09-09", state: state, fraction: fraction, reason: reason,
               finished: ago.map { now.addingTimeInterval(-$0) })
    }
    private func shown(_ facts: R.Fact...) -> RoomUpload? { R.shown(facts, now: now, opened: opened) }

    func testNothingIsShownWithNothingToUpload() { XCTAssertNil(shown()) }

    func testItIsSaidFromTheFirstMomentToTheLast() {
        XCTAssertEqual(shown(fact("a", .starting))?.stage, .starting)
        XCTAssertEqual(shown(fact("a", .running, 0.404))?.stage, .going(percent: 40))
        XCTAssertEqual(shown(fact("a", .running, 1))?.stage, .going(percent: 99), "not there yet")
        XCTAssertEqual(shown(fact("a", .done, 1, ago: 3))?.stage, .done)
        XCTAssertNil(shown(fact("a", .done, 1, ago: 30)), "it leaves by itself")
    }

    func testAWaitSaysWhy() {
        let wait = shown(fact("a", .starting, reason: "Waiting for Wi-Fi"))
        XCTAssertEqual(wait?.stage, .waiting("Waiting for Wi-Fi"))
        XCTAssertEqual(R.header(wait!), ["Design weekly", "Waiting for Wi-Fi"])
    }

    func testAFailureStaysUntilAnsweredButNotOneFromBefore() {
        XCTAssertEqual(shown(fact("a", .failed, reason: "Your cloud is full.", ago: 500))?.stage, .stopped("Your cloud is full."))
        XCTAssertNil(shown(fact("a", .failed, ago: 5_000)))
    }

    func testTheOneThatMovesIsShownAndTheRestCounted() {
        let one = shown(fact("a", .queued), fact("b", .running, 0.1), fact("c", .done, 1, ago: 2))
        XCTAssertEqual(one?.id, "b")
        XCTAssertEqual(one?.more, 1)
    }

    func testANameIsKeptWithoutItsDate() {
        XCTAssertEqual(R.name("Design weekly - 2026-12-28 09-09"), "Design weekly")
        XCTAssertEqual(R.name("Plan - B"), "Plan - B")
    }
}
