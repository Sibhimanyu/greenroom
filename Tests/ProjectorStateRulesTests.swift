import XCTest

final class ProjectorStateRulesTests: XCTestCase {
    private typealias R = ProjectorStateRules
    private let main = R.Display(uuid: "MAIN", isMain: true)
    private let tv = R.Display(uuid: "TV", isMain: false)
    private let other = R.Display(uuid: "OTHER", isMain: false)

    func testCapsFacts() {
        XCTAssertEqual(R.capsFacts(open: true, waitingForDisplay: false).projector, true)
        XCTAssertNil(R.capsFacts(open: true, waitingForDisplay: false).reason)
        XCTAssertEqual(R.capsFacts(open: false, waitingForDisplay: false).projector, false)
        XCTAssertNil(R.capsFacts(open: false, waitingForDisplay: false).reason)
        XCTAssertEqual(R.capsFacts(open: false, waitingForDisplay: true).reason, .noDisplay)
        XCTAssertNil(R.capsFacts(open: true, waitingForDisplay: true).reason, "open wins")
    }

    func testTheConsoleLineFollowsTheRoomScreenChoice() {
        XCTAssertNil(R.projectorLine(reason: nil, projector: false, open: false, presenterSharing: true), "the presenter's laptop is the audience screen")
        XCTAssertEqual(R.projectorLine(reason: .off, projector: true, open: false, presenterSharing: true), R.offLine)
        XCTAssertEqual(R.projectorLine(reason: .noDisplay, projector: true, open: false, presenterSharing: true), R.noDisplayLine)
        XCTAssertNil(R.projectorLine(reason: nil, projector: true, open: true, presenterSharing: true))
        XCTAssertNil(R.projectorLine(reason: .off, projector: true, open: false, presenterSharing: false))
    }

    func testCapsWords() {
        let off = StageControlWords.capsAsking(fps: 30, projector: false, reason: "noDisplay")
        XCTAssertTrue(off.contains(#""projector":false"#) && off.contains(#""reason":"noDisplay""#))
        XCTAssertTrue(StageControlWords.capsAsking(fps: 30, projector: true, reason: "noDisplay").contains(#""reason":"noDisplay""#), "This Mac or a hop device that is not showing yet stays share-only")
        XCTAssertFalse(StageControlWords.capsAsking(fps: 30, projector: false, reason: "junk").contains("reason"))
        XCTAssertFalse(StageControlWords.caps.contains("reason"))
    }

    func testDisplayGoneWaitsAndNeverMoves() {
        XCTAssertEqual(R.onDisplaysChanged(open: true, waiting: false, roomUUID: "TV", displays: [main, tv]), .nothing)
        XCTAssertEqual(R.onDisplaysChanged(open: true, waiting: false, roomUUID: "TV", displays: [main]), .waitForDisplay)
        XCTAssertEqual(R.onDisplaysChanged(open: true, waiting: false, roomUUID: "TV", displays: [main, other]), .waitForDisplay, "another display is not its own")
    }

    func testDisplayBack() {
        XCTAssertEqual(R.onDisplaysChanged(open: false, waiting: true, roomUUID: "TV", displays: [main]), .nothing)
        XCTAssertEqual(R.onDisplaysChanged(open: false, waiting: true, roomUUID: "TV", displays: [main, tv]), .reopen(onDisplay: "TV"))
        XCTAssertEqual(R.onDisplaysChanged(open: false, waiting: true, roomUUID: "TV", displays: [main, other]), .reopen(onDisplay: "OTHER"))
        XCTAssertEqual(R.onDisplaysChanged(open: false, waiting: false, roomUUID: "TV", displays: [main, tv]), .nothing, "closed by the host stays closed")
    }

    func testReturnTarget() {
        XCTAssertEqual(R.returnTarget(lastUUID: "TV", displays: [main, other, tv]), "TV")
        XCTAssertEqual(R.returnTarget(lastUUID: "GONE", displays: [main, other, tv]), "OTHER")
        XCTAssertNil(R.returnTarget(lastUUID: "MAIN", displays: [main]), "never the main screen")
        XCTAssertEqual(R.returnTarget(lastUUID: "MAIN", displays: [main, tv]), "TV")
    }

    func testFreshness() {
        XCTAssertEqual(R.freshness(quietFor: nil), .live)
        XCTAssertEqual(R.freshness(quietFor: 0), .holdLast)
        XCTAssertEqual(R.freshness(quietFor: 2.9), .holdLast)
        XCTAssertEqual(R.freshness(quietFor: 3), .waitingCard)
        XCTAssertNil(R.quietNote(quietFor: nil))
        XCTAssertNil(R.quietNote(quietFor: 9.9))
        XCTAssertEqual(R.quietNote(quietFor: 10), "No new picture from the presenter for 10 s")
    }

    func testProjectorLine() {
        XCTAssertNil(R.projectorLine(open: true, waitingForDisplay: false, presenterSharing: true))
        XCTAssertNil(R.projectorLine(open: false, waitingForDisplay: false, presenterSharing: false))
        XCTAssertEqual(R.projectorLine(open: false, waitingForDisplay: false, presenterSharing: true), "Audience screen off \u{00B7} presenter still sharing")
        XCTAssertTrue(R.projectorLine(open: false, waitingForDisplay: true, presenterSharing: true)!.contains("waiting for its display"))
    }

    func testQuietMessageParses() {
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"quiet","on":true}"#), .quiet(on: true))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"quiet","on":false}"#), .quiet(on: false))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"quiet"}"#), .unknown)
    }

    func testScreenMessageParses() {
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"screen","state":"none"}"#), .screen(live: false))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"screen","state":"live"}"#), .screen(live: true))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"screen","state":"x"}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"screen"}"#), .unknown)
    }
}
