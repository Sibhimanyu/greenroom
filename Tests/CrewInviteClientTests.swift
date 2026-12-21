import XCTest

@MainActor
final class CrewInviteClientTests: XCTestCase {
    private func make(_ t: FakeServiceTransport, signedIn: Bool = true) -> CrewInviteClient {
        CrewInviteClient(service: ServiceClient(origin: "https://svc.example", transport: t, token: { "T" }, onSignedOut: {}), isSignedIn: { signedIn },
                         now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }
    private let list = #"{"plans":[{"id":"p1","title":"Review","plannedAt":1800003600000,"state":"planned","invites":[]}]}"#

    func testRefreshFillsThePlansAndOffersToday() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, list)]
        let c = make(t)
        await c.refresh()
        XCTAssertEqual(c.plans.map(\.id), ["p1"]); XCTAssertEqual(c.offered.map(\.id), ["p1"])
        XCTAssertEqual(t.requests[0].url?.path, "/api/plans")
    }

    func testRefreshReadsThePlansAndTheMergedUpcomingTogether() async {
        let t = FakeServiceTransport()
        let c = make(t)
        await c.refresh()
        XCTAssertEqual(Set(t.requests.compactMap { $0.url?.path }), ["/api/plans", UpcomingRules.path])
    }

    func testSignedOutSendsNothing() async {
        let t = FakeServiceTransport()
        let c = make(t, signedIn: false)
        await c.refresh()
        XCTAssertTrue(t.requests.isEmpty)
    }

    func testRefreshWordsEachFailure() async {
        let t = FakeServiceTransport(); t.script = [.fail(URLError(.timedOut)), .reply(200, "{}"), .reply(500, "x")]   // plans, upcoming, plans
        let c = make(t)
        await c.refresh(); XCTAssertEqual(c.problem, CrewInviteRules.couldNotReach)
        await c.refresh(); XCTAssertEqual(c.problem, CrewInviteRules.didNotGoThrough)
    }

    func testLivePlanIsMadeAndBoundWithTheHostKey() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, #"{"plan":{"id":"p9","title":"T","state":"live","sessionCode":"ABC"}}"#), .reply(200, list)]
        let c = make(t)
        let plan = await c.createLivePlan(title: "T", code: "ABC", hostKey: "HK")
        XCTAssertEqual(plan?.id, "p9")
        XCTAssertEqual(t.requests[0].httpMethod, "POST"); XCTAssertEqual(t.requests[0].url?.path, "/api/plans")
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "X-Host-Key"), "HK")
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "X-Greenroom"), "1")
        let body = try! JSONSerialization.jsonObject(with: t.requests[0].httpBody!) as! [String: Any]
        XCTAssertEqual((body["live"] as? [String: String])?["code"], "ABC")
    }

    func testInviteGoesOutOnePerAddressAndNamesTheFailures() async {
        let t = FakeServiceTransport()
        t.script = [.reply(200, #"{"invite":{"id":"i1","email":"a@x.com","role":"operator","mail":"sent","link":"L1"}}"#), .reply(400, "{}"), .reply(200, list)]
        let c = make(t)
        let r = await c.invite(["a@x.com", "b@x.com"], role: "operator", to: "p1")
        XCTAssertEqual(r.invites.map(\.id), ["i1"]); XCTAssertEqual(r.failed, ["b@x.com"])
        XCTAssertEqual(t.requests[0].url?.path, "/api/plans/p1/invites")
        XCTAssertEqual(c.links["i1"], "L1")
    }

    func testStartingBindsThePlanWithTheHostKeyAndCodeOnce() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, "{}"), .reply(200, list)]
        let c = make(t)
        c.chosenPlanID = "p1"
        await c.bindChosen(code: "ABC", hostKey: "HK")
        XCTAssertNil(c.chosenPlanID)
        XCTAssertEqual(t.requests[0].url?.path, "/api/plans/p1/start")
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "X-Host-Key"), "HK")
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "X-Greenroom"), "1")
        await c.bindChosen(code: "ABC", hostKey: "HK")
        XCTAssertEqual(t.requests.count, 3)   // nothing chosen: nothing sent (the others are the refresh: plans, then upcoming)
    }

    func testCancelAndRevokeUseTheContractsRoutes() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, "{}"), .reply(200, "{}"), .reply(200, list)]
        let c = make(t)
        let a = await c.cancel("p1"); let b = await c.revoke(planID: "p1", inviteID: "i1")
        XCTAssertTrue(a && b)
        XCTAssertEqual(t.requests.map { $0.url!.path }, ["/api/plans/p1/cancel", "/api/plans/p1/invites/i1/revoke", "/api/plans", UpcomingRules.path])
    }
}
