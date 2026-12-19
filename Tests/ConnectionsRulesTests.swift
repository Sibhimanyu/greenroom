import XCTest

/// Connections under the Greenroom account (docs/specs/connections.md): the list, the own-app pull and push, and the sign-in decision.
final class ConnectionsRulesTests: XCTestCase {
    private typealias R = ConnectionsRules
    private func json(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o) }

    func testListReadsThreeServicesAndIgnoresUnknownOnes() {
        let d = json(["vaultReady": true, "services": [
            ["id": "zoom", "connected": false, "configured": true, "label": "", "since": 0, "ownApp": ["set": true, "broken": false]],
            ["id": "youtube", "connected": false, "ownApp": ["set": false]],
            ["id": "workdrive", "connected": true, "configured": true, "label": "Zoho WorkDrive \u{00B7} IN", "since": 1_700_000_000_000.0, "ownApp": NSNull()],
            ["id": "mail"]]])
        let l = R.decodeList(d, status: 200)
        XCTAssertEqual(l?.rows.count, 3)
        XCTAssertEqual(l?.vaultReady, true)
        XCTAssertEqual(l?.row(.zoom)?.ownAppSet, true)
        XCTAssertEqual(l?.row(.workdrive)?.connected, true)
        XCTAssertNotNil(l?.row(.workdrive)?.since)
        XCTAssertNil(l?.row(.youtube)?.since)
        XCTAssertNil(R.decodeList(d, status: 401))
        XCTAssertNil(R.decodeList(Data("x".utf8), status: 200))
    }

    func testPullKeepsKnownKeysAndLeavesBrokenOnesOut() {
        let d = json(["ownApps": [
            "zoom": ["fields": ["sdkClientId": " sid ", "sdkClientSecret": "s", "s2sAccountId": "", "bogus": "x"], "updated": 5],
            "youtube": ["fields": ["clientId": "", "clientSecret": ""], "broken": true]]])
        let p = R.decodePull(d, status: 200)
        XCTAssertEqual(p?[.zoom], ["sdkClientId": "sid", "sdkClientSecret": "s"])
        XCTAssertNil(p?[.youtube], "a row the server cannot read is not an empty one")
        XCTAssertNil(R.decodePull(d, status: 403), "a page's answer carries no secrets and is not read")
    }

    func testPushBodyCarriesEveryKeySoClearedFieldsAreCleared() throws {
        let body = R.pushBody(["clientId": " a ", "junk": "z"], .youtube)
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: [String: String]])
        XCTAssertEqual(o["fields"], ["clientId": "a", "clientSecret": ""])
        XCTAssertEqual(R.ownAppKeys(.zoom).count, 5)
        XCTAssertTrue(R.ownAppKeys(.workdrive).isEmpty)
    }

    func testSignInDecision() {
        let a = ["clientId": "a", "clientSecret": "s"], b = ["clientId": "b", "clientSecret": "s"]
        XCTAssertEqual(R.decide(local: [:], server: [:], .youtube), .nothing)
        XCTAssertEqual(R.decide(local: a, server: a, .youtube), .nothing)
        XCTAssertEqual(R.decide(local: ["clientId": " a "], server: ["clientId": "a"], .youtube), .nothing, "spaces are not a difference")
        XCTAssertEqual(R.decide(local: [:], server: a, .youtube), .fillLocal(a), "the account's copy wins when this Mac has none")
        XCTAssertEqual(R.decide(local: a, server: [:], .youtube), .upload(a), "this Mac's copy goes up when the account has none")
        XCTAssertEqual(R.decide(local: a, server: b, .youtube), .ask)
        XCTAssertEqual(R.decide(local: ["clientId": "a"], server: a, .youtube), .ask, "a half and a whole is still a difference to ask about")
    }

    func testWords() {
        XCTAssertEqual(R.statusLine(.zoom, row: nil, localSet: false), "No app set up yet.")
        XCTAssertEqual(R.statusLine(.youtube, row: nil, localSet: true), "Your own app is set up on this Mac only.")
        let wd = R.Row(service: .workdrive, connected: true, configured: true, label: "Zoho WorkDrive", since: nil, ownAppSet: false, ownAppBroken: false)
        XCTAssertEqual(R.statusLine(.workdrive, row: wd, localSet: false), "Connected \u{00B7} Zoho WorkDrive")
        XCTAssertEqual(R.statusLine(.workdrive, row: nil, localSet: false), "Checking\u{2026}")
        XCTAssertTrue(R.conflictText(.zoom).contains("Zoom"))
    }
}
