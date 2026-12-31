import XCTest

/// S18 / R54.8: the Projector at up to 60 fps, the recording at 30.
final class ProjectorPacingTests: XCTestCase {
    func testTargetIsSixtyOnlyWithTheProjectorOpenAndAGreatOrUnjudgedConnection() {
        XCTAssertEqual(ProjectorPacing.targetFPS(projectorOpen: false, verdict: nil), 30)
        XCTAssertEqual(ProjectorPacing.targetFPS(projectorOpen: false, verdict: .great), 30)
        XCTAssertEqual(ProjectorPacing.targetFPS(projectorOpen: true, verdict: nil), 60)
        XCTAssertEqual(ProjectorPacing.targetFPS(projectorOpen: true, verdict: .great), 60)
        XCTAssertEqual(ProjectorPacing.targetFPS(projectorOpen: true, verdict: .ok), 30)
        XCTAssertEqual(ProjectorPacing.targetFPS(projectorOpen: true, verdict: .weak), 30)
    }

    func testCaptureIsSixtyOnlyWhileTheProjectorIsOpen() {
        XCTAssertEqual(ProjectorPacing.captureFPS(projectorOpen: true), 60)
        XCTAssertEqual(ProjectorPacing.captureFPS(projectorOpen: false), 30)
    }

    func testTheFirstDrawIsImmediate() {
        XCTAssertEqual(ProjectorPacing.decide(now: 10, lastDraw: nil, arrived: false), .now)
        XCTAssertEqual(ProjectorPacing.decide(now: 10, lastDraw: nil, arrived: true), .now)
    }

    func testAnArrivalDrawsNowWhenSixtiethOfASecondHasPassedElseWaitsForTheRest() {
        XCTAssertEqual(ProjectorPacing.decide(now: 10.0167, lastDraw: 10, arrived: true), .now)
        guard case .wait(let s) = ProjectorPacing.decide(now: 10.005, lastDraw: 10, arrived: true) else { return XCTFail("should wait") }
        XCTAssertEqual(s, ProjectorPacing.minInterval - 0.005, accuracy: 1e-9)
        XCTAssertLessThan(s, 1.0 / 60)
    }

    func testAStillPictureDrawsNothingBetweenFallbacks() {
        XCTAssertEqual(ProjectorPacing.decide(now: 10.1, lastDraw: 10, arrived: false), .idle)
        XCTAssertEqual(ProjectorPacing.decide(now: 10.49, lastDraw: 10, arrived: false), .idle)
        XCTAssertEqual(ProjectorPacing.decide(now: 10.5, lastDraw: 10, arrived: false), .now)   // 2 a second: cards stay fresh
    }

    func testSixtyArrivalsASecondAreAllDrawnAndNoMore() {
        var last: TimeInterval?, drawn = 0
        for i in 0..<240 {   // 120 arrivals/s offered for 2 s: the cap holds it to 60/s
            let now = Double(i) / 120
            if ProjectorPacing.decide(now: now, lastDraw: last, arrived: true) == .now { last = now; drawn += 1 }
        }
        XCTAssertEqual(Double(drawn) / 2, 60, accuracy: 6)
    }

    func testCapsAskForTheTargetAndKeepTheOldWords() {
        XCTAssertTrue(StageControlWords.capsAsking(fps: 60).contains(#""fps":60"#))
        XCTAssertTrue(StageControlWords.capsAsking(fps: 30).contains(#""fps":30"#))
        XCTAssertTrue(StageControlWords.capsAsking(fps: 45).contains(#""fps":30"#))
        XCTAssertTrue(StageControlWords.capsAsking(fps: 60).contains(#""videoData":true"#))
        XCTAssertTrue(StageControlWords.caps.contains(#""fps":30"#))
        // The projector flag is separate from fps: open on a weak link is projector true at 30.
        XCTAssertTrue(StageControlWords.caps.contains(#""projector":false"#))
        XCTAssertTrue(StageControlWords.capsAsking(fps: 60, projector: true).contains(#""projector":true"#))
        let weak = StageControlWords.capsAsking(fps: 30, projector: true)
        XCTAssertTrue(weak.contains(#""projector":true"#) && weak.contains(#""fps":30"#))
    }

    func testTheConsoleLineReportsSixtyWhenTheFeedIsSixty() {
        let q = StageConsoleRules.videoQuality(width: 1920, height: 1080, fps: 59.6, kbps: 8000, limit: nil)
        XCTAssertTrue(q.subtitle.contains("60 fps"), q.subtitle)
    }

    // MARK: A room's audience screen, on a scripted clock

    /// Runs the pacing over `seconds`, with words changing at `changes` and something moving in `moving`; the
    /// times it drew.
    private func drawn(_ seconds: Double, changes: [Double] = [], moving: ClosedRange<Double>? = nil) -> [Double] {
        var last: Double? = 0, pending = false, out: [Double] = [], changes = changes
        var due = ProjectorPacing.fallbackInterval
        var now = 0.0
        while now < seconds {
            now += 0.001
            let changed = changes.first.map { $0 <= now } ?? false
            if changed { changes.removeFirst(); pending = true }
            guard changed || now >= due else { continue }
            let moves = moving.map { $0.contains(now) } ?? false
            switch ProjectorPacing.decide(now: now, lastDraw: last, arrived: pending, moving: moves) {
            case .now:
                out.append(now); last = now; pending = false
                due = now + (moving.map { $0.contains(now) } ?? false ? ProjectorPacing.movingInterval : ProjectorPacing.fallbackInterval)
            case .wait(let s): due = now + s
            case .idle: due = (last ?? now) + ProjectorPacing.fallbackInterval
            }
        }
        return out
    }

    func testAStillPageKeepsTheSlowTick() {
        XCTAssertEqual(drawn(10).count, 19, accuracy: 2)
    }

    func testAChatLineIsDrawnAtOnce() throws {
        let at = try XCTUnwrap(drawn(2, changes: [1.2]).first { $0 >= 1.2 })
        XCTAssertLessThan(at - 1.2, 0.02)
    }

    func testAFadeAGlideAndACameraDrawThirtyASecond() {
        for (length, from) in [(0.3, 1.0), (0.6, 1.0), (5.0, 1.0)] {
            let times = drawn(7, changes: [from], moving: from...(from + length)).filter { (from...(from + length)).contains($0) }
            XCTAssertEqual(Double(times.count), length * 30, accuracy: 2, "\(length) s of movement")
            XCTAssertLessThan(zip(times.dropFirst(), times).map(-).max() ?? 1, 0.036)
        }
        // And back to the slow tick after it.
        let after = drawn(5, changes: [1], moving: 1...1.6).filter { $0 > 2 }
        XCTAssertLessThanOrEqual(after.count, 7)
    }

    /// Day 31: a room's audience screen is drawn 30 times a second at most, and 60 is not asked of anybody for it.
    func testARoomIsDrawnThirtyASecondAtMost() {
        XCTAssertEqual(ProjectorPacing.decide(now: 1.02, lastDraw: 1, arrived: true), .now)
        XCTAssertNotEqual(ProjectorPacing.decide(now: 1.02, lastDraw: 1, arrived: true, room: true), .now)
        XCTAssertEqual(ProjectorPacing.decide(now: 1.034, lastDraw: 1, arrived: true, room: true), .now)
        XCTAssertEqual(ProjectorPacing.captureFPS(projectorOpen: true, room: true), 30)
        XCTAssertEqual(ProjectorPacing.targetFPS(projectorOpen: true, verdict: .great, room: true), 30)
    }

    func testTheMeterSaysRateAndAge() {
        var meter = AudienceScreenMeter()
        var lines: [(Double, String)] = []
        for i in 0..<(70 * 30) {
            let now = Double(i) / 30
            if let line = meter.drew(at: now, age: 0.012) { lines.append((now, line)) }
        }
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].0, 2, accuracy: 0.05)
        XCTAssertEqual(lines[1].0, 62, accuracy: 0.1)
        XCTAssertEqual(lines[1].1, "Audience screen: 30 frames a second, shared picture 12 ms old (most 12 ms).")
    }
}
