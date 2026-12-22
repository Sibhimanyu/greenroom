import XCTest

final class YouTubeRetryTests: XCTestCase {
    func testOnceThenNoMoreUntilItWorks() {
        var g = ConnectRetryRules.Gate()
        XCTAssertTrue(g.take("a.mp4"))
        XCTAssertFalse(g.take("a.mp4"), "a connection that keeps failing never loops")
        XCTAssertTrue(g.take("b.mp4"))
        g.reset("a.mp4")
        XCTAssertTrue(g.take("a.mp4"))
    }

    func testOnlyAConnectFailureIsRetried() {
        XCTAssertTrue(ConnectRetryRules.wantsRetry(needsConnect: true))
        XCTAssertFalse(ConnectRetryRules.wantsRetry(needsConnect: false))
    }

    func testTheReconnectAndConnectProblemsOfferTheirButton() {
        for kind in [YouTubeProblem.Kind.signInEnded, .notConnected] {
            let p = YouTubeErrorRules.problem(kind, sharedApp: true)
            XCTAssertTrue(p.actions.contains { $0 == .connect || $0 == .reconnect }, "\(kind)")
        }
        XCTAssertFalse(YouTubeErrorRules.problem(.connection, sharedApp: true).actions.contains { $0 == .connect || $0 == .reconnect })
    }
}
