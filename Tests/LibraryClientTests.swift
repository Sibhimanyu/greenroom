import XCTest

@MainActor
final class LibraryClientTests: XCTestCase {
    private func make(_ t: FakeServiceTransport, token: String? = "T", signedIn: Bool = true) -> LibraryClient {
        LibraryClient(service: ServiceClient(origin: "https://svc.example", transport: t, token: { token }, onSignedOut: {}), isSignedIn: { signedIn })
    }
    private let list = #"{"sessions":[{"id":"s1","title":"Mine","mine":true},{"id":"s2","title":"Theirs","mine":false,"owner":{"name":"Meera"}}]}"#

    func testRefreshFillsTheRowsAndTheSharedOnes() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, list)]
        let c = make(t)
        await c.refresh()
        XCTAssertEqual(c.rows.map(\.id), ["s1", "s2"])
        XCTAssertEqual(c.sharedRows.map(\.id), ["s2"])
        XCTAssertTrue(c.loaded)
        XCTAssertNil(c.listProblem)
    }

    func testRefreshWordsEachFailure() async {
        let t = FakeServiceTransport()
        t.script = [.fail(URLError(.timedOut)), .reply(500, "x"), .reply(200, "[]")]
        let c = make(t)
        await c.refresh(); XCTAssertEqual(c.listProblem, "Couldn\u{2019}t reach Greenroom."); XCTAssertTrue(c.loaded)
        await c.refresh(); XCTAssertEqual(c.listProblem, "Couldn\u{2019}t read the list. Try again.")
        await c.refresh(); XCTAssertEqual(c.listProblem, "Couldn\u{2019}t read the list. Try again.")
    }

    func testSignedOutClearsTheList() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, list)]
        let c = make(t)
        await c.refresh()
        XCTAssertFalse(c.rows.isEmpty)
        t.script = [.reply(401, "{}")]
        await c.refresh()
        XCTAssertTrue(c.rows.isEmpty)
        XCTAssertFalse(c.loaded)
    }

    func testSaveEndedSendsTheHostKeyAndRetriesOnceOn5xx() async {
        let t = FakeServiceTransport(); t.script = [.reply(503, "x"), .reply(200, "{}")]
        let c = make(t)
        await c.saveEnded(code: "ABC", hostKey: "HK", title: "T", started: Date(), ended: Date(), crew: [], retryDelay: 1)
        XCTAssertEqual(t.requests.count, 2)
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "X-Host-Key"), "HK")
        XCTAssertNil(c.saveProblem)
    }

    func testSaveEndedDoesNotRetryA4xxAndSaysSo() async {
        let t = FakeServiceTransport(); t.script = [.reply(403, "x")]
        let c = make(t)
        await c.saveEnded(code: "ABC", hostKey: "HK", title: "T", started: Date(), ended: Date(), crew: [], retryDelay: 1)
        XCTAssertEqual(t.requests.count, 1)
        XCTAssertEqual(c.saveProblem, "The last session was not saved to your account.")
    }

    func testSaveEndedSendsNothingWhenSignedOut() async {
        let t = FakeServiceTransport()
        await make(t, signedIn: false).saveEnded(code: "ABC", hostKey: "HK", title: "T", started: Date(), ended: Date(), crew: [])
        XCTAssertTrue(t.requests.isEmpty)
    }

    // L10: a session is listed from its start; the same call is made again, with the end, by End session.
    func testSaveStartedSendsNoEndWithTheHostKeyAndRefreshesTheList() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, #"{"id":"s9","open":true}"#), .reply(200, list)]
        let c = make(t)
        let ok = await c.saveStarted(code: "123456", hostKey: "HK", title: "Optics", started: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertTrue(ok)
        XCTAssertEqual(t.requests.count, 2)
        XCTAssertEqual(t.requests[0].httpMethod, "POST")
        XCTAssertEqual(t.requests[0].value(forHTTPHeaderField: "X-Host-Key"), "HK")
        let body = (try? JSONSerialization.jsonObject(with: t.requests[0].httpBody ?? Data())) as? [String: Any]
        XCTAssertNil(body?["ended"])
        XCTAssertEqual(body?["started"] as? Int, 1_700_000_000_000)
        XCTAssertEqual(c.rows.map(\.id), ["s1", "s2"])
    }

    func testSaveStartedIsQuietWhenItFailsAndNothingWhenSignedOut() async {
        let t = FakeServiceTransport(); t.script = [.reply(503, "x")]
        let c = make(t)
        let ok = await c.saveStarted(code: "123456", hostKey: "HK", title: "T", started: Date())
        XCTAssertFalse(ok)
        XCTAssertNil(c.saveProblem, "End session makes the row if the start never got through")
        let none = FakeServiceTransport()
        let quiet = await make(none, signedIn: false).saveStarted(code: "1", hostKey: "HK", title: "T", started: Date())
        XCTAssertFalse(quiet)
        XCTAssertTrue(none.requests.isEmpty)
    }

    func testARefusedScheduledSessionIsSavedAsAnUnscheduledOne() async {
        let t = FakeServiceTransport(); t.script = [.reply(409, #"{"error":"used"}"#), .reply(200, #"{"id":"s9","open":true}"#)]
        let r = await make(t).makeRoomRow(code: "123456", hostKey: "HK", title: "T", started: Date(timeIntervalSince1970: 1_700_000_000), session: "s1")
        XCTAssertEqual(r, .made(id: "s9"))
        func body(_ i: Int) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: t.requests[i].httpBody ?? Data())) as? [String: Any] }
        XCTAssertEqual(body(0)?["session"] as? String, "s1"); XCTAssertNil(body(1)?["session"])
    }

    func testNeverStartedRowsAreNotRecordings() async {
        let rows = #"{"sessions":[{"id":"a","title":"Done","started":1700000000000,"ended":1700000100000,"mine":true},{"id":"b","title":"Next","started":0,"plannedAt":1800000000000,"state":"scheduled","mine":true},{"id":"c","title":"Gone","started":0,"plannedAt":1600000000000,"state":"missed","mine":true}]}"#
        let t = FakeServiceTransport(); t.script = [.reply(200, rows)]
        let c = make(t)
        await c.refresh()
        XCTAssertEqual(c.rows.map(\.id), ["a"])
        XCTAssertEqual(c.unstarted.map(\.id), ["b", "c"])
        let past = CrewUpcomingRules.pastDue(c.unstarted, known: [])
        XCTAssertEqual(past.map(\.id), ["c"]); XCTAssertEqual(past.first?.state, "missed")
    }

    func testAddLocalSendsTheKeyWithNoHostKeyAndSaysSoWhenItFails() async {
        let t = FakeServiceTransport(); t.script = [.reply(200, #"{"id":"s7"}"#), .reply(200, #"{"sessions":[{"id":"s7","title":"Rehearsal","mine":true}]}"#), .reply(403, "x"),
                                                     .reply(200, #"{"id":"gone"}"#), .reply(200, list)]
        let c = make(t)
        let s = AccountRules.LocalSession(id: "2026-12-19-rehearsal", title: "Rehearsal", started: Date(timeIntervalSince1970: 1_700_000_000), ended: Date(timeIntervalSince1970: 1_700_000_600), mode: .stage)
        let id = await c.addLocal(s)
        XCTAssertEqual(id, "s7")
        XCTAssertNil(t.requests[0].value(forHTTPHeaderField: "X-Host-Key"))
        let body = (try? JSONSerialization.jsonObject(with: t.requests[0].httpBody ?? Data())) as? [String: Any]
        XCTAssertEqual(body?["key"] as? String, "2026-12-19-rehearsal")
        XCTAssertNil(body?["code"])
        XCTAssertEqual(body?["mode"] as? String, "stage", "a Stage session is not listed as a Recording")
        let again = await c.addLocal(s)
        XCTAssertNil(again)
        XCTAssertEqual(c.saveProblem, "That session was not added to your account.")
        let unlisted = await c.addLocal(s)
        XCTAssertNil(unlisted, "taken, but the account does not list it (a deleted row): not said to be there")
    }
}
