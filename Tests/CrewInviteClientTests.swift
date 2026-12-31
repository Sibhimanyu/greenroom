import XCTest

@MainActor
final class CrewInviteClientTests: XCTestCase {
    private func make(_ t: FakeServiceTransport, signedIn: Bool = true) -> CrewInviteClient {
        CrewInviteClient(service: ServiceClient(origin: "https://svc.example", transport: t, token: { "T" }, onSignedOut: {}), isSignedIn: { signedIn },
                         now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }
    private let list = #"{"items":[{"kind":"session","relation":"owner","id":"p1","title":"Review","plannedAt":1800003600000,"start":1800003600000,"state":"scheduled","mode":"stage","invites":[]},{"kind":"zoom","id":"zoom-9","title":"Z","start":1800007200000,"zoomMeetingId":"9","canSetUp":true}],"zoom":{"status":"ok"}}"#

    private func body(_ r: URLRequest) -> [String: Any] { (try! JSONSerialization.jsonObject(with: r.httpBody!)) as! [String: Any] }

    func testRefreshFillsTheOneStoreFromUpcomingAndOffersToday() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, list)]
        let c = make(t)
        await c.refresh()
        XCTAssertEqual(c.plans.map(\.id), ["p1"]); XCTAssertEqual(c.offered.map(\.id), ["p1"])
        XCTAssertEqual(t.requests.map { $0.url!.path }, [UpcomingRules.path])
        XCTAssertEqual(c.zoomStarts["9"], Date(timeIntervalSince1970: 1_800_007_200))
        XCTAssertTrue(c.canSetUp(zoomID: "9")); XCTAssertFalse(c.canSetUp(zoomID: ""))
    }

    func testSignedOutSendsNothing() async {
        let t = FakeServiceTransport()
        let c = make(t, signedIn: false)
        await c.refresh()
        await c.watch("p1")
        XCTAssertTrue(t.requests.isEmpty)
        XCTAssertFalse(c.canSetUp(zoomID: "9"))
    }

    func testRefreshWordsEachFailure() async {
        let t = FakeServiceTransport(); t.script = [.fail(URLError(.timedOut)), .reply(500, "x")]
        let c = make(t)
        await c.refresh(); XCTAssertEqual(c.problem, CrewInviteRules.couldNotReach)
        await c.refresh(); XCTAssertEqual(c.problem, CrewInviteRules.didNotGoThrough)
    }

    func testSchedulingAndSetUpUseTheSessionScheduleRoute() async {
        let t = FakeServiceTransport()
        t.script = [.reply(200, #"{"session":{"id":"s9","title":"T","state":"scheduled","mode":"stage"}}"#), .reply(200, list),
                    .reply(200, #"{"session":{"id":"s10","title":"Z","state":"scheduled","mode":"meeting","zoomMeetingId":"9"}}"#), .reply(200, list)]
        let c = make(t)
        let a = await c.schedule(title: "T", at: Date(timeIntervalSince1970: 1_800_000_100))
        XCTAssertEqual(a?.id, "s9")
        XCTAssertEqual(t.requests[0].httpMethod, "POST"); XCTAssertEqual(t.requests[0].url?.path, "/api/library/sessions/schedule")
        XCTAssertEqual(body(t.requests[0])["mode"] as? String, "stage"); XCTAssertNil(body(t.requests[0])["zoomMeetingId"])
        let b = await c.setUp(zoomID: "9", title: "Z", at: Date(timeIntervalSince1970: 1_800_000_100))
        XCTAssertEqual(b?.mode, "meeting")
        XCTAssertEqual(t.requests[2].url?.path, "/api/library/sessions/schedule")
        XCTAssertEqual(body(t.requests[2])["mode"] as? String, "meeting"); XCTAssertEqual(body(t.requests[2])["zoomMeetingId"] as? String, "9")
    }

    func testRenameIsAPatchOnTheSession() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, #"{"session":{"id":"p1","title":"New"}}"#), .reply(200, list)]
        let c = make(t)
        let ok = await c.rename("p1", title: "New", at: Date(timeIntervalSince1970: 1_800_000_100), baseRev: 2)
        XCTAssertTrue(ok)
        XCTAssertEqual(t.requests[0].httpMethod, "PATCH"); XCTAssertEqual(t.requests[0].url?.path, "/api/library/sessions/p1")
        XCTAssertEqual(body(t.requests[0])["baseRev"] as? Int, 2)
    }

    func testAWatchedSessionReadsItsInvitesAndRecordingAndStaysFresh() async {
        let answer = #"{"session":{"id":"77","title":"Live","state":"live","mode":"stage"},"invites":[{"id":"i1","email":"a@x.com","role":"presenter","state":"joined","link":"L1"}],"canInvite":["operator"],"recording":{"available":true,"canShare":true}}"#
        let t = FakeServiceTransport(); t.script = [.reply(200, answer), .reply(200, list), .reply(200, answer)]
        let c = make(t)
        await c.watch("77")
        XCTAssertEqual(t.requests[0].url?.path, "/api/library/sessions/77/invites")
        XCTAssertEqual(c.plan("77")?.invites.map(\.id), ["i1"]); XCTAssertEqual(c.links["i1"], "L1")
        XCTAssertEqual(c.plan("77")?.recording, .init(available: true, canShare: true))
        XCTAssertEqual(c.plans.map(\.id), [], "a live unscheduled session is not on Upcoming")
        await c.refresh()
        XCTAssertEqual(t.requests.map { $0.url!.path }, ["/api/library/sessions/77/invites", UpcomingRules.path, "/api/library/sessions/77/invites"])
    }

    func testInviteGoesOutOnePerAddressAndNamesTheFailures() async {
        let t = FakeServiceTransport()
        t.script = [.reply(200, #"{"invite":{"id":"i1","email":"a@x.com","role":"operator","mail":"sent","link":"L1"}}"#), .reply(400, "{}"), .reply(200, list)]
        let c = make(t)
        let r = await c.invite(["a@x.com", "b@x.com"], role: "operator", to: "p1")
        XCTAssertEqual(r.invites.map(\.id), ["i1"]); XCTAssertEqual(r.failed, ["b@x.com"])
        XCTAssertEqual(t.requests[0].url?.path, "/api/library/sessions/p1/invites")
        XCTAssertEqual(c.links["i1"], "L1")
    }

    func testTheChosenSessionIsTakenOnce() {
        let c = make(FakeServiceTransport())
        c.chosenSessionID = "p1"
        XCTAssertEqual(c.takeChosen(), "p1")
        XCTAssertNil(c.takeChosen())
    }

    func testCancelRevokeAndShareUseTheSessionRoutes() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, "{}"), .reply(200, "{}"), .reply(200, list), .reply(200, "{}"), .reply(200, list)]
        let c = make(t)
        let a = await c.cancel("p1"); let b = await c.revoke(sessionID: "p1", inviteID: "i1"); let s = await c.shareRecording(sessionID: "p1", inviteID: "i2")
        XCTAssertTrue(a && b && s)
        XCTAssertEqual(t.requests.map { $0.url!.path }, ["/api/library/sessions/p1/cancel", "/api/library/sessions/p1/invites/i1/revoke", UpcomingRules.path,
                                                         "/api/library/sessions/p1/invites/i2/share-recording", UpcomingRules.path])
    }
}
