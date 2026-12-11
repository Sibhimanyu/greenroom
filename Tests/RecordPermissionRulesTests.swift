import XCTest

/// Recording as a participant (docs/specs/studio-recording.md, R16): the state machine behind
/// asking the host, waiting, starting on allow, refusal and the Ask again limit.
final class RecordPermissionRulesTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 5_000)
    private let refusal = "The host did not allow recording, so only your own picture and sound are recorded."

    private func participant(needed: Bool = true, canStart: Bool = false, supportAsk: Bool = true) -> (RecordPermissionRules, RecordPermissionRules.Outcome) {
        var r = RecordPermissionRules()
        r.apply(.roleChanged(.participant))
        r.apply(.canStart(canStart))
        r.apply(.supportAsk(supportAsk))
        let out = r.apply(.needChanged(needed))
        return (r, out)
    }

    func testNothingNeededMeansNothingAsked() {
        // Spec: studio-recording R16.1
        let (r, out) = participant(needed: false)
        XCTAssertEqual(r.state, .notNeeded)
        XCTAssertFalse(out.requestPrivilege)
        XCTAssertNil(r.sentence)
        XCTAssertFalse(r.feedsMayRun)
    }

    func testParticipantNeedingRawDataAsksOnce() {
        // Spec: studio-recording R16.1, R16.2
        var (r, out) = participant()
        XCTAssertTrue(out.requestPrivilege)
        XCTAssertEqual(r.state, .asking)
        XCTAssertEqual(r.sentence, "Waiting for the host to allow recording.")
        XCTAssertFalse(r.feedsMayRun)
        // Asking again about the same need (a tick) sends nothing more.
        XCTAssertFalse(r.apply(.canStart(false)).requestPrivilege)
        XCTAssertFalse(r.apply(.needChanged(true)).requestPrivilege)
    }

    func testAlreadyAllowedAsksNothing() {
        // Spec: studio-recording R16.1
        let (r, out) = participant(canStart: true)
        XCTAssertEqual(r.state, .allowed)
        XCTAssertFalse(out.requestPrivilege)
        XCTAssertTrue(r.feedsMayRun)
        XCTAssertNil(r.sentence)
    }

    func testHostAndCoHostAreAllowed() {
        // Spec: studio-recording R16.3
        for role in [RecordPermissionRules.Role.host, .cohost] {
            var r = RecordPermissionRules()
            r.apply(.canStart(false))
            r.apply(.supportAsk(true))
            let out = r.apply(.roleChanged(role))
            r.apply(.needChanged(true))
            XCTAssertEqual(r.state, .allowed)
            XCTAssertFalse(out.requestPrivilege)
            XCTAssertTrue(r.feedsMayRun)
        }
    }

    func testGrantedStartsTheFeeds() {
        // Spec: studio-recording R16.3
        var (r, _) = participant()
        r.apply(.privilegeGranted)
        XCTAssertEqual(r.state, .allowed)
        XCTAssertTrue(r.feedsMayRun)
        XCTAssertNil(r.sentence)
    }

    func testMadeCoHostWhileWaitingCountsAsAllowed() {
        // Spec: studio-recording R16.3
        var (r, _) = participant()
        r.apply(.roleChanged(.cohost))
        XCTAssertEqual(r.state, .allowed)
    }

    func testDeniedGivesTheSentenceAndNoAutomaticReask() {
        // Spec: studio-recording R16.4
        var (r, _) = participant()
        let out = r.apply(.privilegeDenied)
        XCTAssertEqual(r.state, .refused)
        XCTAssertEqual(r.sentence, refusal)
        XCTAssertFalse(out.requestPrivilege)
        XCTAssertFalse(r.apply(.needChanged(true)).requestPrivilege)
        XCTAssertFalse(r.apply(.canStart(false)).requestPrivilege)
        XCTAssertFalse(r.feedsMayRun)
    }

    func testZoomNotSupportingAskingIsRefusalWithoutAsking() {
        // Spec: studio-recording R16.4
        let (r, out) = participant(supportAsk: false)
        XCTAssertEqual(r.state, .unsupported)
        XCTAssertFalse(out.requestPrivilege)
        XCTAssertEqual(r.sentence, refusal)
        XCTAssertFalse(r.canAskAgain(now: t0))
        XCTAssertFalse(r.offersAskAgain)
    }

    func testAskAgainOnlyOnceAMinute() {
        // Spec: studio-recording R16.4
        var (r, _) = participant()
        r.apply(.privilegeDenied)
        r.noteAsked(at: t0)
        XCTAssertTrue(r.offersAskAgain)
        XCTAssertFalse(r.canAskAgain(now: t0.addingTimeInterval(59)))
        XCTAssertFalse(r.apply(.askAgainTapped(t0.addingTimeInterval(59))).requestPrivilege)
        XCTAssertEqual(r.state, .refused)
        XCTAssertTrue(r.canAskAgain(now: t0.addingTimeInterval(60)))
        let out = r.apply(.askAgainTapped(t0.addingTimeInterval(60)))
        XCTAssertTrue(out.requestPrivilege)
        XCTAssertEqual(r.state, .asking)
        // And the minute starts again from that tap.
        r.apply(.privilegeDenied)
        XCTAssertFalse(r.canAskAgain(now: t0.addingTimeInterval(100)))
        XCTAssertTrue(r.canAskAgain(now: t0.addingTimeInterval(120)))
    }

    func testAskAgainWhenNeverRefusedDoesNothing() {
        // Spec: studio-recording R16.4
        var (r, _) = participant()
        XCTAssertFalse(r.apply(.askAgainTapped(t0)).requestPrivilege)
        XCTAssertEqual(r.state, .asking)
    }

    func testRevokedMidTakeStopsFeedsWithItsOwnSentence() {
        // Spec: studio-recording R16.5
        var (r, _) = participant()
        r.apply(.privilegeGranted)
        XCTAssertTrue(r.feedsMayRun)
        let out = r.apply(.privilegeRevoked)
        XCTAssertFalse(r.feedsMayRun)
        XCTAssertEqual(r.state, .refused)
        XCTAssertEqual(r.sentence, "The host took recording permission away, so only your own picture and sound are recorded.")
        XCTAssertFalse(out.requestPrivilege, "no automatic re-ask")
    }

    func testRevokedWhenNotAllowedIsIgnored() {
        // Spec: studio-recording R16.5
        var (r, _) = participant()
        r.apply(.privilegeRevoked)
        XCTAssertEqual(r.state, .asking)
    }

    func testLosingHostRoleAsksAgain() {
        // Spec: studio-recording R16.3
        var r = RecordPermissionRules()
        r.apply(.roleChanged(.host))
        r.apply(.supportAsk(true))
        r.apply(.needChanged(true))
        XCTAssertEqual(r.state, .allowed)
        r.apply(.roleChanged(.participant))
        let out = r.apply(.canStart(false))
        XCTAssertTrue(out.requestPrivilege)
        XCTAssertEqual(r.state, .asking)
    }

    func testNeedEndingForgetsTheRefusal() {
        // Spec: studio-recording R16.1
        var (r, _) = participant()
        r.apply(.privilegeDenied)
        r.apply(.needChanged(false))
        XCTAssertEqual(r.state, .notNeeded)
        XCTAssertNil(r.sentence)
        let out = r.apply(.needChanged(true))
        XCTAssertEqual(r.state, .asking)
        XCTAssertTrue(out.requestPrivilege)
    }
}
