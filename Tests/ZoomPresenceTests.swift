import XCTest

final class ZoomPresenceTests: XCTestCase {
    typealias P = ZoomPresenceRules

    func testOnlyAZoomRefusalOfTheOwnKeysCountsAgainstThem() {
        XCTAssertEqual(P.health(afterFailure: .keysRefused, usingOwnKeys: true, before: .unknown), .ownAppBroken)
        XCTAssertEqual(P.health(afterFailure: .other, usingOwnKeys: true, before: .ok), .ok, "a network failure says nothing")
        XCTAssertEqual(P.health(afterFailure: .keysRefused, usingOwnKeys: false, before: .unknown), .unknown, "not their keys")
        XCTAssertEqual(P.health(afterSuccessUsingOwnKeys: true, before: .ownAppBroken), .ok)
        XCTAssertEqual(P.health(afterSuccessUsingOwnKeys: false, before: .ownAppBroken), .ownAppBroken)
    }

    func testTheReport() {
        let own = P.report(usable: true, account: nil, usingOwnApps: true, health: .ownAppBroken)
        XCTAssertEqual(own, P.Report(connected: true, name: "your own Zoom app", ownAppBroken: true))
        XCTAssertEqual(P.report(usable: true, account: "Ada Lovelace", usingOwnApps: false, health: .ownAppBroken).ownAppBroken, false)
        XCTAssertEqual(P.report(usable: false, account: nil, usingOwnApps: false, health: .unknown), P.Report(connected: false, name: "", ownAppBroken: false))
    }

    func testTheBody() throws {
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        let o = try JSONSerialization.jsonObject(with: P.body(P.Report(connected: true, name: "Ada", ownAppBroken: false), at: at)) as? [String: Any]
        XCTAssertEqual(o?["connected"] as? Bool, true); XCTAssertEqual(o?["name"] as? String, "Ada")
        XCTAssertEqual(o?["at"] as? Int, 1_700_000_000_000); XCTAssertEqual(o?["ownAppBroken"] as? Bool, false)
        XCTAssertEqual(((try JSONSerialization.jsonObject(with: P.body(P.Report(connected: true, name: String(repeating: "x", count: 200), ownAppBroken: false), at: at)) as? [String: Any])?["name"] as? String)?.count, 80)
    }

    func testWhenItIsSent() {
        let t = Date(timeIntervalSince1970: 0)
        let a = P.Report(connected: true, name: "Ada", ownAppBroken: false)
        XCTAssertTrue(P.shouldSend(last: nil, now: a, at: t))
        XCTAssertFalse(P.shouldSend(last: (a, t), now: a, at: t.addingTimeInterval(60)))
        XCTAssertTrue(P.shouldSend(last: (a, t), now: a, at: t.addingTimeInterval(20 * 60)))
        var b = a; b.ownAppBroken = true
        XCTAssertTrue(P.shouldSend(last: (a, t), now: b, at: t.addingTimeInterval(1)))
    }

    func testEitherSideCanSayItIsBroken() {
        XCTAssertTrue(P.showsBroken(local: .ownAppBroken, account: nil))
        XCTAssertTrue(P.showsBroken(local: .unknown, account: "own_app_broken"))
        XCTAssertFalse(P.showsBroken(local: .ok, account: nil))
    }

    func testTheListCarriesTheAccountsVerdict() {
        let d = Data(#"{"vaultReady":true,"services":[{"id":"zoom","connected":false,"ownApp":{"set":true},"problem":"own_app_broken"},{"id":"youtube","ownApp":{"set":false}}]}"#.utf8)
        let l = ConnectionsRules.decodeList(d, status: 200)
        XCTAssertEqual(l?.row(.zoom)?.problem, "own_app_broken"); XCTAssertNil(l?.row(.youtube)?.problem)
    }
}
