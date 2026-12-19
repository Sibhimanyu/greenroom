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
}
