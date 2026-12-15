import XCTest
@testable import GreenroomTests

final class PresenterStateRulesTests: XCTestCase {
    private func state(_ link: StageHostLink.State, _ feed: PresentationRules.Phase, shown: Bool) -> PresentationRules.Phase {
        PresenterStateRules.state(link: link, feed: feed, everShown: shown)
    }

    func testFirstJoinIsWaitingThenConnected() {
        XCTAssertEqual(state(.waiting, .waiting, shown: false), .waiting)
        XCTAssertEqual(state(.connecting, .waiting, shown: false), .waiting)
        XCTAssertEqual(state(.connected, .waiting, shown: false), .connected)
    }

    func testRejoinAfterStopKeepsStopped() {
        XCTAssertEqual(state(.connecting, .stopped, shown: true), .stopped)
        XCTAssertEqual(state(.connected, .stopped, shown: true), .stopped)
    }

    func testRejoinAfterStreamingWithNoNewFramesIsConnectedNotDisconnected() {
        // `joined` takes the feed back to waiting (the video is held); the page says hello only if it shares.
        XCTAssertEqual(state(.connected, .waiting, shown: true), .connected)
        // Even if the old "disconnected" card was up from an earlier bye.
        XCTAssertEqual(state(.connected, .disconnected, shown: true), .connected)
    }

    func testByeOrFailedConnectionIsDisconnected() {
        XCTAssertEqual(state(.waiting, .disconnected, shown: true), .disconnected)
        XCTAssertEqual(state(.waiting, .streaming, shown: true), .disconnected)
        XCTAssertEqual(state(.waiting, .stopped, shown: true), .disconnected)
        XCTAssertEqual(state(.waiting, .slides(current: 1, count: 3), shown: true), .disconnected)
        XCTAssertEqual(state(.waiting, .waiting, shown: true), .disconnected, "link gone after something was shown")
        XCTAssertEqual(state(.noCode, .waiting, shown: false), .waiting)
    }

    func testABriefDropReadsReconnecting() {
        XCTAssertEqual(state(.connecting, .streaming, shown: true), .reconnecting)
        XCTAssertEqual(state(.connecting, .slides(current: 2, count: 3), shown: true), .reconnecting)
        XCTAssertEqual(state(.connecting, .waiting, shown: true), .reconnecting)
        XCTAssertEqual(state(.connecting, .disconnected, shown: true), .reconnecting)
    }

    func testSharingShowsTheFeed() {
        XCTAssertEqual(state(.connected, .streaming, shown: true), .streaming)
        XCTAssertEqual(state(.connected, .slides(current: 2, count: 3), shown: true), .slides(current: 2, count: 3))
    }

    func testWordsForTheNewStates() {
        let R = PresentationRules.self
        XCTAssertEqual(R.statusText(.connected), "Presenter connected \u{00B7} choosing what to present")
        XCTAssertEqual(R.presenterChipValue(.connected), "Connected")
        XCTAssertEqual(R.presenterChipValue(.reconnecting), "Reconnecting\u{2026}")
        XCTAssertEqual(PresentationRules.StatusCard.waiting.title, "Waiting for the presenter")
        XCTAssertEqual(StageConsoleRules.presenter(.connected).tone, .live)
        XCTAssertTrue(StageConsoleRules.presenterConnected(.connected, link: .connected))
    }
}
