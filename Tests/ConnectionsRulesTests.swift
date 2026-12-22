import XCTest

/// Connections under the Greenroom account (docs/specs/connections.md): the list, the own-app pull and push, and the sign-in decision.
final class ConnectionsRulesTests: XCTestCase {
    func testKeySharingRequiresExplicitConsent() {
        XCTAssertTrue(ConnectionsRules.askToShareKeys(choice: nil, hasLocalKeys: true, signedIn: true))
        XCTAssertFalse(ConnectionsRules.askToShareKeys(choice: .macOnly, hasLocalKeys: true, signedIn: true))
        XCTAssertFalse(ConnectionsRules.askToShareKeys(choice: nil, hasLocalKeys: false, signedIn: true))
        XCTAssertFalse(ConnectionsRules.mayPushKeys(nil))
        XCTAssertFalse(ConnectionsRules.mayPushKeys(.macOnly))
        XCTAssertTrue(ConnectionsRules.mayPushKeys(.account))
    }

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

    func testPulledKeepsTheTombstone() {
        let d = json(["ownApps": [
            "zoom": ["fields": ["sdkClientId": "sid"], "updated": 5],
            "youtube": ["fields": ["clientId": "", "clientSecret": ""], "removed": true, "at": 1_700_000_000_000.0, "updated": 0]]])
        let p = R.decodePulled(d, status: 200)
        XCTAssertNil(p?[.zoom]?.removedAt)
        XCTAssertEqual(p?[.zoom]?.fields, ["sdkClientId": "sid"])
        XCTAssertEqual(p?[.youtube]?.removedAt, 1_700_000_000_000.0)
        XCTAssertTrue(p?[.youtube]?.fields.isEmpty ?? false)
        XCTAssertNil(R.decodePulled(d, status: 403))
    }

    func testATombstoneNewerThanTheLastEditClearsThisMacAndNeverPushes() {
        let mine: R.Fields = ["clientId": "a", "clientSecret": "b"]
        let gone = R.Pulled(fields: [:], removedAt: 2000)
        XCTAssertEqual(R.decidePull(local: mine, server: gone, editedAt: 1000, .youtube), .clearLocal)
        XCTAssertEqual(R.decidePull(local: mine, server: gone, editedAt: nil, .youtube), .clearLocal, "no recorded edit: the account wins")
        XCTAssertEqual(R.decidePull(local: [:], server: gone, editedAt: nil, .youtube), .nothing)
    }

    func testAnEditAfterTheRemovalIsSentAgain() {
        let mine: R.Fields = ["clientId": "a"]
        XCTAssertEqual(R.decidePull(local: mine, server: R.Pulled(fields: [:], removedAt: 2000), editedAt: 3000, .youtube), .upload(mine))
    }

    func testAnEmptyAccountWithoutATombstoneStillTakesTheFirstUpload() {
        let mine: R.Fields = ["sdkClientId": "x"]
        XCTAssertEqual(R.decidePull(local: mine, server: R.Pulled(fields: [:], removedAt: nil), editedAt: nil, .zoom), .upload(mine))
        XCTAssertEqual(R.decidePull(local: [:], server: R.Pulled(fields: mine, removedAt: nil), editedAt: nil, .zoom), .fillLocal(mine))
        XCTAssertEqual(R.decidePull(local: mine, server: R.Pulled(fields: mine, removedAt: nil), editedAt: 5, .zoom), .nothing)
        XCTAssertEqual(R.decidePull(local: mine, server: R.Pulled(fields: ["sdkClientId": "y"], removedAt: nil), editedAt: 5, .zoom), .ask)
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

    // MARK: Settings > Connections (docs/specs/connections-ux.md)

    func testConnectorStateWords() {
        XCTAssertEqual(R.connectorState(ready: true, signedIn: true, accountAvailable: true), .connected)
        XCTAssertEqual(R.connectorState(ready: true, signedIn: false, accountAvailable: true), .thisMacOnly)
        XCTAssertEqual(R.connectorState(ready: false, signedIn: true, accountAvailable: true), .setUpNeeded)
        XCTAssertEqual(R.connectorState(ready: false, signedIn: false, accountAvailable: true), .setUpNeeded)
        // A build with no Account tab cannot sign in, so "only on this Mac" would point at nothing.
        XCTAssertEqual(R.connectorState(ready: true, signedIn: false, accountAvailable: false), .connected)
        XCTAssertEqual([R.ConnectorState.connected, .setUpNeeded, .comingSoon, .thisMacOnly].map(\.word),
                       ["Connected", "Set up needed", "Coming soon", "On this Mac only"])
    }

    func testChannelsLine() {
        XCTAssertEqual(R.channelsLine(count: 0, firstName: nil), "No channel connected")
        XCTAssertEqual(R.channelsLine(count: 1, firstName: "Sample Channel"), "Connected as Sample Channel")
        XCTAssertEqual(R.channelsLine(count: 3, firstName: "Sample Channel"), "3 channels connected")
    }

    func testDeepLinkIDsPickTheConnector() {
        XCTAssertEqual(R.connector(forTabID: "zoom"), .zoom)
        XCTAssertEqual(R.connector(forTabID: "youtube"), .youtube)
        XCTAssertEqual(R.connector(forTabID: "workdrive"), .workdrive)
        XCTAssertEqual(R.connector(forTabID: R.tabID), .zoom)
        XCTAssertNil(R.connector(forTabID: "devices"))
    }

    func testWorkDriveIsListedOnlyWhereTheAccountExists() {
        XCTAssertEqual(R.listed(accountAvailable: true), [.zoom, .youtube, .workdrive])
        XCTAssertEqual(R.listed(accountAvailable: false), [.zoom, .youtube])
    }

    func testGuideCardsLeadZoomToItsOwnAppSetupAndHoldWorkDriveBehindSignIn() {
        var f = R.GuideFacts()
        var cards = R.guideCards(f)
        XCTAssertEqual(cards.map(\.service), [.zoom, .youtube, .workdrive])
        XCTAssertEqual(cards[0].primary, "Set up your own Zoom app")
        XCTAssertEqual(cards[0].state, .setUpNeeded)
        XCTAssertTrue(cards[0].line.contains("coming soon"))
        XCTAssertEqual(cards[1].primary, "Connect YouTube")
        XCTAssertEqual(cards[1].primaryReason, "Sign in to Greenroom first.", "YouTube is held by the account")
        XCTAssertEqual(cards[1].state, .setUpNeeded)
        XCTAssertEqual(cards[2].primaryReason, "Sign in to Greenroom first.")
        f.signedIn = true; f.zoomReady = true; f.zoomLine = "Your own Zoom apps are ready"; f.youtubeChannels = 2; f.workDriveReady = true
        cards = R.guideCards(f)
        XCTAssertEqual(cards.map(\.state), [.connected, .connected, .connected])
        XCTAssertEqual(cards[0].primary, "Edit setup\u{2026}")
        XCTAssertEqual(cards[1].primary, "Add a channel")
        XCTAssertEqual(cards[1].line, "2 channels connected")
        f.signedIn = false; f.youtubeChannels = 0; f.skipped = [.youtube, .zoom]
        cards = R.guideCards(f)
        XCTAssertEqual(cards[0].state, .thisMacOnly, "Zoom works but nobody is signed in to Greenroom")
        XCTAssertFalse(cards[0].skipped, "one that works is never shown as skipped")
        XCTAssertTrue(cards[1].skipped)
        f.accountAvailable = false
        XCTAssertEqual(R.guideCards(f).map(\.service), [.zoom, .youtube])
    }

    func testGuideNextTitleOnTheSignInStepIsSkipUntilSignedIn() {
        XCTAssertEqual(R.guideNextTitle(onAccountPage: false), "Skip for now")
        XCTAssertEqual(R.guideNextTitle(onAccountPage: true), "Connect your services")
    }
}
