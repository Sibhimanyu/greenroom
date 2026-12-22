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
}
