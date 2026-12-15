import XCTest

// Spec: docs/specs/stage-mode.md S9.10 (cards animate in and out): the pure "card transition" state.
final class CardMotionRulesTests: XCTestCase {
    private typealias Track = CardTrack<String>
    private let T = CardMotion.self

    private func shown(_ card: String, at t0: TimeInterval = 100, reduce: Bool = false) -> Track {
        var track = Track()
        track.set(card, at: t0, reduceMotion: reduce)
        return track
    }

    func testEnterStartsHiddenAndLowerThenSettlesAtFullAndInPlace() {
        let track = shown("A")
        let start = track.sprites(at: 100)
        XCTAssertEqual(start.count, 1)
        XCTAssertEqual(start[0].alpha, 0, accuracy: 1e-9)
        XCTAssertEqual(start[0].drop, T.slide, accuracy: 1e-9)
        let mid = track.sprites(at: 100 + T.enterDuration / 4)[0]
        XCTAssertGreaterThan(mid.alpha, 0.5, "ease-out: most of the fade is early")
        XCTAssertLessThan(mid.alpha, 1)
        XCTAssertGreaterThan(mid.drop, -0.01)
        let end = track.sprites(at: 100 + T.enterDuration + 1e-6)[0]
        XCTAssertEqual(end.alpha, 1, accuracy: 1e-9)
        XCTAssertEqual(end.drop, 0, accuracy: 1e-9)
        XCTAssertFalse(track.isAnimating(at: 100 + T.enterDuration + 1e-6))
        XCTAssertTrue(track.isAnimating(at: 100.1))
    }

    func testEnterOvershootsUpAFraction() {
        let track = shown("A")
        let lows = stride(from: 0.0, through: T.enterDuration, by: 0.005).map { track.sprites(at: 100 + $0)[0].drop }
        XCTAssertLessThan(lows.min() ?? 0, 0, "a slight settle: a hair above its place before resting")
        XCTAssertGreaterThan(lows.min() ?? 0, -0.02)
        XCTAssertTrue(stride(from: 0.0, through: T.enterDuration, by: 0.005).allSatisfy { track.sprites(at: 100 + $0)[0].alpha <= 1 })
    }

    func testExitFadesAndDropsThenIsGone() {
        var track = shown("A")
        track.set(nil, at: 101, reduceMotion: false)
        let start = track.sprites(at: 101)[0]
        XCTAssertEqual(start.alpha, 1, accuracy: 1e-9)
        XCTAssertEqual(start.drop, 0, accuracy: 1e-9)
        let mid = track.sprites(at: 101 + T.exitDuration / 2)[0]
        XCTAssertGreaterThan(mid.alpha, 0); XCTAssertLessThan(mid.alpha, 1)
        XCTAssertGreaterThan(mid.drop, 0)
        XCTAssertTrue(track.sprites(at: 101 + T.exitDuration + 1e-6).isEmpty)
        XCTAssertFalse(track.isAnimating(at: 101 + T.exitDuration + 1e-6))
    }

    func testExitIsFasterThanEnter() {
        XCTAssertLessThan(T.exitDuration, T.enterDuration)
        XCTAssertEqual(T.enterDuration, 0.35, accuracy: 1e-9)
        XCTAssertEqual(T.exitDuration, 0.25, accuracy: 1e-9)
    }

    func testReduceMotionIsAPlainFadeWithNoMovement() {
        var track = shown("A", reduce: true)
        for dt in stride(from: 0.0, through: 0.4, by: 0.02) {
            let s = track.sprites(at: 100 + dt)
            XCTAssertEqual(s.first?.drop ?? 0, 0, accuracy: 1e-9)
        }
        XCTAssertEqual(track.sprites(at: 100 + T.reducedDuration + 1e-6)[0].alpha, 1, accuracy: 1e-9)
        XCTAssertLessThan(T.reducedDuration, T.enterDuration)
        track.set(nil, at: 101, reduceMotion: true)
        XCTAssertEqual(track.sprites(at: 101.05)[0].drop, 0, accuracy: 1e-9)
        XCTAssertTrue(track.sprites(at: 101 + T.reducedDuration + 1e-6).isEmpty)
    }

    func testSwapCrossFadesWithNoGap() {
        var track = shown("A")
        track.set("B", at: 101, reduceMotion: false)   // A is fully in by then
        for dt in stride(from: 0.0, to: T.swapDuration, by: 0.01) {
            let s = track.sprites(at: 101 + dt)
            XCTAssertEqual(s.count, 2, "both cards are drawn during the swap, never exit then enter")
            XCTAssertGreaterThan(s.map(\.alpha).reduce(0, +), 0.5, "no empty gap at \(dt)")
        }
        let mid = track.sprites(at: 101 + T.swapDuration / 2)
        XCTAssertEqual(mid.map(\.card), ["A", "B"], "the new one draws on top")
        XCTAssertEqual(mid[0].drop, 0, accuracy: 1e-9, "the old one only fades")
        let end = track.sprites(at: 101 + T.swapDuration + 1e-6)
        XCTAssertEqual(end.map(\.card), ["B"])
        XCTAssertEqual(end[0].alpha, 1, accuracy: 1e-9)
    }

    func testHideDuringEnterReversesFromWhereItIs() {
        var track = shown("A")
        let t = 100 + T.enterDuration * 0.3
        let before = track.sprites(at: t)[0]
        track.set(nil, at: t, reduceMotion: false)
        let after = track.sprites(at: t)[0]
        XCTAssertEqual(after.alpha, before.alpha, accuracy: 1e-9, "no jump")
        XCTAssertEqual(after.drop, before.drop, accuracy: 1e-9)
        var last = after.alpha
        for dt in stride(from: 0.01, through: T.exitDuration, by: 0.01) {
            let a = track.sprites(at: t + dt).first?.alpha ?? 0
            XCTAssertLessThanOrEqual(a, last + 1e-9, "only goes down"); last = a
        }
        XCTAssertTrue(track.sprites(at: t + T.exitDuration + 1e-6).isEmpty)
    }

    func testShowAgainDuringExitComesBackFromWhereItIs() {
        var track = shown("A")
        track.set(nil, at: 101, reduceMotion: false)
        let t = 101 + T.exitDuration * 0.5
        let before = track.sprites(at: t)[0]
        track.set("A", at: t, reduceMotion: false)
        let after = track.sprites(at: t)
        XCTAssertEqual(after.count, 1, "the same card comes back, not a second copy")
        XCTAssertEqual(after[0].alpha, before.alpha, accuracy: 1e-9)
        XCTAssertTrue(track.sprites(at: t + T.enterDuration + 1e-6).first.map { $0.alpha == 1 } ?? false)
    }

    func testSameCardAgainChangesNothing() {
        var track = shown("A")
        let a = track.sprites(at: 100.1)
        track.set("A", at: 100.1, reduceMotion: false)
        XCTAssertEqual(track.sprites(at: 100.1).map(\.alpha), a.map(\.alpha))
    }

    func testSnapShowsAtRestAndPruneDropsFinished() {
        var track = Track()
        track.snap(to: "A")
        XCTAssertEqual(track.sprites(at: 5).map(\.alpha), [1])
        XCTAssertFalse(track.isAnimating(at: 5))
        track.set(nil, at: 6, reduceMotion: false)
        track.prune(at: 7)
        XCTAssertTrue(track.sprites(at: 6.1).isEmpty)
    }
}
