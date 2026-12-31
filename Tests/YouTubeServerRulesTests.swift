import XCTest

/// One YouTube connection per account, held by the server (docs/specs/youtube-channels.md M1-M12).
final class YouTubeServerRulesTests: XCTestCase {
    func testSignedOutBuildDoesNotClaimThereIsNoAccount() {
    }
    func testLegacyChannelAndMoveOffer() {
        let old = YouTubeChannel(name: "Channel", avatarURL: nil)
        XCTAssertEqual(YouTubeServerRules.legacyChannel(saved: old, tokenPresent: true, serverChannelCount: 0)?.id, "legacy")
        XCTAssertNil(YouTubeServerRules.legacyChannel(saved: old, tokenPresent: false, serverChannelCount: 0))
        XCTAssertNil(YouTubeServerRules.legacyChannel(saved: old, tokenPresent: true, serverChannelCount: 1))
        XCTAssertNil(YouTubeServerRules.legacyChannel(saved: nil, tokenPresent: true, serverChannelCount: 0))
        XCTAssertTrue(YouTubeServerRules.offerMove(signedIn: true, tokenPresent: true, serverChannelCount: 0, offered: false))
        XCTAssertFalse(YouTubeServerRules.offerMove(signedIn: false, tokenPresent: true, serverChannelCount: 0, offered: false))
        XCTAssertFalse(YouTubeServerRules.offerMove(signedIn: true, tokenPresent: true, serverChannelCount: nil, offered: false))
        XCTAssertFalse(YouTubeServerRules.offerMove(signedIn: true, tokenPresent: true, serverChannelCount: 0, offered: true))
        XCTAssertNil(YouTubeServerRules.recordedChannelID("legacy"))
        XCTAssertEqual(YouTubeServerRules.recordedChannelID("UC123"), "UC123")
        XCTAssertFalse(YouTubeServerRules.legacyClientIsShared(issuedBy: nil))
        XCTAssertTrue(YouTubeServerRules.legacyClientIsShared(issuedBy: "shared"))
        XCTAssertTrue(YouTubeServerRules.warnAutomaticUpload(automatic: true, ready: false))
        XCTAssertFalse(YouTubeServerRules.warnAutomaticUpload(automatic: false, ready: false))
        XCTAssertFalse(YouTubeServerRules.warnAutomaticUpload(automatic: true, ready: true))
    }

    private typealias R = YouTubeServerRules

    private func ch(_ id: String, _ name: String = "", reconnect: Bool = false) -> YouTubeConnectedChannel {
        YouTubeConnectedChannel(id: id, name: name.isEmpty ? "Channel \(id)" : name, avatarURL: nil, needsReconnect: reconnect)
    }
    private func listing(_ channels: [YouTubeConnectedChannel] = [], own: Bool = false, tail: String = "",
                         problem: YouTubeAppProblem? = nil, configured: Bool = true) -> YouTubeListing {
        YouTubeListing(configured: configured, channels: channels, ownApp: own, clientIdTail: tail, problem: problem)
    }
    private func page(signedIn: Bool = true, _ l: YouTubeListing? = nil, connecting: Bool = false, defaultID: String = "",
                      notice: Bool = false) -> R.Page {
        R.page(.init(signedIn: signedIn, listing: l, connecting: connecting, defaultID: defaultID, notice: notice))
    }

    func testTheCardSaysWhichGoogleAppIsInUseAndRemoveSitsOnTheBrokenOne() {
        XCTAssertTrue(page(listing()).usesGreenroomApp)
        XCTAssertFalse(page(listing(own: true, tail: "\u{2026}1")).usesGreenroomApp)
        let broken = page(listing(own: true, problem: .ownAppBroken))
        XCTAssertEqual(broken.problem?.canRemoveOwnApp, true)
        XCTAssertFalse(broken.usesGreenroomApp)
        // After Remove the next listing has no own app and no problem: the card flips and Connect opens.
        let after = page(listing())
        XCTAssertTrue(after.usesGreenroomApp); XCTAssertNil(after.problem); XCTAssertNil(after.connect?.reason)
    }

    // MARK: Decoding

    func testTheChannelListDecodes() {
        let d = Data(#"""
        {"configured":true,"channels":[{"id":"UC1","name":"Maths","avatar":"https://x/a.png","since":5,"needsReconnect":true},{"id":"UC2","name":"Art","avatar":""},{"name":"no id"}],
         "app":{"own":true,"clientIdTail":"\u2026abc123"},"problem":"own_app_broken"}
        """#.utf8)
        let l = R.decodeListing(d, status: 200)
        XCTAssertEqual(l?.channels.map(\.id), ["UC1", "UC2"])
        XCTAssertEqual(l?.channels.first?.avatarURL, "https://x/a.png")
        XCTAssertNil(l?.channels.last?.avatarURL)
        XCTAssertEqual(l?.channels.map(\.needsReconnect), [true, false])
        XCTAssertEqual(l?.ownApp, true)
        XCTAssertEqual(l?.clientIdTail, "\u{2026}abc123")
        XCTAssertEqual(l?.problem, .ownAppBroken)
    }

    func testAnythingButAGoodListIsNoList() {
        XCTAssertNil(R.decodeListing(Data("{}".utf8), status: 500))
        XCTAssertNil(R.decodeListing(Data("nope".utf8), status: 200))
        XCTAssertNil(R.decodeListing(Data(#"{"channels":[],"problem":"x"}"#.utf8), status: 200)?.problem)
    }

    func testConnectAnswers() {
        XCTAssertEqual(R.decodeConnect(Data(#"{"url":"https://accounts.google.com/x"}"#.utf8), status: 200),
                       .open(URL(string: "https://accounts.google.com/x")!))
        XCTAssertEqual(R.decodeConnect(Data(#"{"url":"javascript:alert(1)"}"#.utf8), status: 200), .failed)
        XCTAssertEqual(R.decodeConnect(Data(#"{"error":"own_app_broken","message":"Gone."}"#.utf8), status: 409),
                       .refused(problem: .ownAppBroken, message: "Gone."))
        XCTAssertEqual(R.decodeConnect(Data(#"{"error":"greenroom_app_broken"}"#.utf8), status: 503),
                       .refused(problem: .greenroomAppBroken, message: R.Words.greenroomAppBroken))
        XCTAssertEqual(R.decodeConnect(Data("x".utf8), status: 500), .failed)
    }

    func testTokenAnswers() {
        let ok = Data(#"{"accessToken":"ya29.x","expiresAt":1700000000000}"#.utf8)
        XCTAssertEqual(R.decodeToken(ok, status: 200), .token("ya29.x", expiresAt: Date(timeIntervalSince1970: 1_700_000_000)))
        XCTAssertEqual(R.decodeToken(Data(#"{"error":"reconnect"}"#.utf8), status: 410), .reconnect)
        XCTAssertEqual(R.decodeToken(Data(), status: 404), .missing)
        XCTAssertEqual(R.decodeToken(Data(), status: 429), .failed)
        XCTAssertEqual(R.decodeToken(Data("{}".utf8), status: 200), .failed)
    }

    // MARK: The token cache

    func testATokenIsKeptUntilSixtySecondsBeforeItExpires() {
        var cache = R.TokenCache()
        let now = Date(timeIntervalSince1970: 1_000)
        cache.store("t", expiresAt: now.addingTimeInterval(600), channelID: "A")
        XCTAssertEqual(cache.valid(channelID: "A", now: now), "t")
        XCTAssertEqual(cache.valid(channelID: "A", now: now.addingTimeInterval(539)), "t")
        XCTAssertNil(cache.valid(channelID: "A", now: now.addingTimeInterval(540)), "60 s before it ends it is asked for again")
        XCTAssertNil(cache.valid(channelID: "A", now: now.addingTimeInterval(700)))
        XCTAssertNil(cache.valid(channelID: "B", now: now), "each channel has its own")
    }

    func testForgettingATokenIsPerChannel() {
        var cache = R.TokenCache()
        let now = Date()
        cache.store("a", expiresAt: now.addingTimeInterval(900), channelID: "A")
        cache.store("b", expiresAt: now.addingTimeInterval(900), channelID: "B")
        cache.forget(channelID: "A")
        XCTAssertNil(cache.valid(channelID: "A", now: now))
        XCTAssertEqual(cache.valid(channelID: "B", now: now), "b")
        cache.forgetAll()
        XCTAssertNil(cache.valid(channelID: "B", now: now))
    }

    // MARK: Connecting

    func testTheConnectEndsWhenANewChannelShows() {
        XCTAssertFalse(R.connectFinished(before: [ch("A")], now: [ch("A")]))
        XCTAssertTrue(R.connectFinished(before: [ch("A")], now: [ch("A"), ch("B")]))
        XCTAssertTrue(R.connectFinished(before: [], now: [ch("A")]))
    }

    func testAReconnectEndsWhenTheChannelNoLongerNeedsIt() {
        XCTAssertFalse(R.connectFinished(before: [ch("A", reconnect: true)], now: [ch("A", reconnect: true)]))
        XCTAssertTrue(R.connectFinished(before: [ch("A", reconnect: true)], now: [ch("A")]))
    }

    func testThePollingTimes() {
        XCTAssertEqual(R.pollEvery, 3)
        XCTAssertEqual(R.pollFor, 180)
        XCTAssertEqual(R.refreshEvery, 30)
    }

    // MARK: Which channel

    func testTheDefaultChannelPrefersTheChosenThenAUsableOne() {
        let list = [ch("A", reconnect: true), ch("B"), ch("C")]
        XCTAssertEqual(R.defaultChannel(in: list, defaultID: "C")?.id, "C")
        XCTAssertEqual(R.defaultChannel(in: list, defaultID: "gone")?.id, "B")
        XCTAssertEqual(R.defaultChannel(in: [ch("A", reconnect: true)], defaultID: "")?.id, "A")
        XCTAssertNil(R.defaultChannel(in: [], defaultID: ""))
    }

    func testAnUploadUsesTheAskedForChannelElseTheDefault() {
        let list = [ch("A"), ch("B")]
        XCTAssertEqual(R.resolved(requested: "B", in: list, defaultID: "A")?.id, "B")
        XCTAssertNil(R.resolved(requested: "gone", in: list, defaultID: "B"), "a missing channel is never replaced by the default")
        XCTAssertTrue(R.isMissing(requested: "gone", in: list))
        XCTAssertFalse(R.isMissing(requested: "", in: list))
        XCTAssertFalse(R.isMissing(requested: nil, in: []))
        XCTAssertEqual(R.resolved(requested: "legacy", in: list, defaultID: "B")?.id, "B")
        let missing = YouTubeErrorRules.channelMissing("Acme Talks")
        XCTAssertTrue(missing.detail.hasPrefix("Acme Talks isn"))
        XCTAssertEqual(missing.actions, [.connect, .chooseChannel, .openStudio])
        XCTAssertEqual(R.resolved(requested: nil, in: list, defaultID: "")?.id, "A")
        XCTAssertEqual(R.resolved(requested: "", in: list, defaultID: "B")?.id, "B")
    }

    func testTheSheetStartsOnAChannelThatCanTakeTheUpload() {
        XCTAssertEqual(R.initialSelection([ch("A", reconnect: true), ch("B")], defaultID: "A"), "B")
        XCTAssertNil(R.initialSelection([ch("A", reconnect: true)], defaultID: "A"))
    }

    // MARK: The old Mac-only sign-in

    func testTheMigrationDecision() {
        XCTAssertEqual(R.migration(oldTokenPresent: false, noticeShown: false, serverChannels: 0), .nothing)
        XCTAssertEqual(R.migration(oldTokenPresent: false, noticeShown: false, serverChannels: 2), .nothing)
        XCTAssertEqual(R.migration(oldTokenPresent: true, noticeShown: false, serverChannels: 0), .showNotice)
        XCTAssertEqual(R.migration(oldTokenPresent: true, noticeShown: true, serverChannels: 0), .nothing, "once")
        XCTAssertEqual(R.migration(oldTokenPresent: true, noticeShown: false, serverChannels: nil), .nothing, "not known yet")
        XCTAssertEqual(R.migration(oldTokenPresent: true, noticeShown: true, serverChannels: 1), .cleanUp)
        XCTAssertEqual(R.migration(oldTokenPresent: true, noticeShown: false, serverChannels: 1), .cleanUp)
    }

    func testTheOldKeychainKeys() {
        XCTAssertEqual(R.oldTokenKeys(savedChannelIDs: ["UC1", "legacy", ""]),
                       ["youtubeRefreshToken", "youtubeRefreshToken.UC1"])
        XCTAssertEqual(R.oldTokenKeys(savedChannelIDs: []), ["youtubeRefreshToken"])
    }

    // MARK: The page

    func testSignedOutSaysToSignIn() {
        let p = page(signedIn: false)
        XCTAssertEqual(p.status, "Sign in to Greenroom to connect YouTube")
        XCTAssertTrue(p.offersSignIn)
        XCTAssertNil(p.connect)
        XCTAssertFalse(p.readyToUpload)
    }

    func testBeforeTheFirstAnswerItIsChecking() {
        let p = page(nil)
        XCTAssertEqual(p.status, "Checking YouTube\u{2026}")
        XCTAssertEqual(p.connect?.reason, "Checking YouTube\u{2026}")
        XCTAssertFalse(p.readyToUpload)
    }

    func testNoChannelOffersConnect() {
        let p = page(listing())
        XCTAssertEqual(p.status, "No channel connected")
        XCTAssertEqual(p.connect, R.ConnectButton(title: "Connect YouTube", reason: nil))
        XCTAssertFalse(p.readyToUpload)
        XCTAssertTrue(p.offersOwnAppSetup)
    }

    func testOneChannelIsReady() {
        let p = page(listing([ch("A", "Maths")]))
        XCTAssertEqual(p.status, "Connected as Maths")
        XCTAssertEqual(p.tone, .good)
        XCTAssertEqual(p.connect?.title, "Add a channel")
        XCTAssertTrue(p.readyToUpload)
        XCTAssertEqual(p.rows.map(\.actions), [[.disconnect]])
        XCTAssertFalse(p.rows[0].isDefault, "no Default tag with one channel")
    }

    func testSeveralChannelsAndTheirButtons() {
        let p = page(listing([ch("A"), ch("B"), ch("C", reconnect: true)]), defaultID: "B")
        XCTAssertEqual(p.status, "2 channels connected", "a channel that needs reconnecting is not counted")
        XCTAssertEqual(p.rows.map(\.isDefault), [false, true, false])
        XCTAssertEqual(p.rows[0].actions, [.makeDefault, .disconnect])
        XCTAssertEqual(p.rows[1].actions, [.disconnect])
        XCTAssertEqual(p.rows[2].actions, [.reconnect, .disconnect])
    }

    func testOnlyReconnectChannelsMeansReconnect() {
        let p = page(listing([ch("A", reconnect: true)]))
        XCTAssertEqual(p.status, "Reconnect YouTube")
        XCTAssertEqual(p.tone, .problem)
        XCTAssertFalse(p.readyToUpload)
    }

    func testConnectingFadesTheButtonWithAReason() {
        let p = page(listing(), connecting: true)
        XCTAssertEqual(p.connect?.reason, R.Words.waiting)
        XCTAssertTrue(p.connecting)
    }

    func testTheOwnAppLine() {
        XCTAssertEqual(page(listing([ch("A")], own: true, tail: "\u{2026}abc123")).ownAppLine, "Using your own Google app (\u{2026}abc123)")
        XCTAssertEqual(page(listing([ch("A")], own: true)).ownAppLine, "Using your own Google app")
        XCTAssertNil(page(listing([ch("A")])).ownAppLine)
        XCTAssertFalse(page(listing([ch("A")], own: true)).offersOwnAppSetup)
    }

    func testABrokenOwnAppSaysSoAndOffersRemove() {
        let p = page(listing([ch("A")], own: true, tail: "\u{2026}abc123", problem: .ownAppBroken))
        XCTAssertEqual(p.problem, R.ProblemLine(message: "Your own Google app no longer works (it was deleted or its secret changed).", canRemoveOwnApp: true))
        XCTAssertNil(p.ownAppLine, "Remove is on the problem line")
        XCTAssertEqual(p.connect?.reason, "Remove your own Google app first.")
        XCTAssertFalse(p.readyToUpload)
    }

    func testABrokenGreenroomAppHasNoAction() {
        let p = page(listing([ch("A")], problem: .greenroomAppBroken))
        XCTAssertEqual(p.problem, R.ProblemLine(message: R.Words.greenroomAppBroken, canRemoveOwnApp: false))
        XCTAssertNotNil(p.connect?.reason)
        XCTAssertFalse(p.readyToUpload)
        XCTAssertFalse(p.offersOwnAppSetup)
    }

    func testNotSetUpOnTheServer() {
        let p = page(listing(configured: false))
        XCTAssertEqual(p.connect?.reason, R.Words.notSetUp)
        XCTAssertFalse(p.offersOwnAppSetup)
    }

    func testTheMigrationNoticeShowsOnThePage() {
        XCTAssertEqual(page(signedIn: false, notice: true).notice, "YouTube is now shared with your Greenroom account on the web. Connect once more.")
        XCTAssertEqual(page(listing(), notice: true).notice, R.Words.notice)
        XCTAssertNil(page(listing()).notice)
    }

    func testRowWords() {
        XCTAssertEqual(R.title(.disconnect), "Disconnect")
        XCTAssertEqual(R.title(.reconnect), "Reconnect")
        XCTAssertEqual(R.title(.makeDefault), "Make default")
        XCTAssertEqual(R.displayName(YouTubeConnectedChannel(id: "A", name: " ", avatarURL: nil)), "YouTube channel")
    }
}
