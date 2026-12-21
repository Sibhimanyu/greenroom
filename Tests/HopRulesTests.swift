import XCTest

final class HopRulesTests: XCTestCase {
    private typealias R = HopRules

    func testChoosingHopWaitsAndChoosingThisMacEndsIt() {
        XCTAssertEqual(R.reduce(.off, .choseHop), .waiting)
        XCTAssertEqual(R.reduce(.live, .choseThisMac), .off)
        XCTAssertEqual(R.reduce(.waiting, .choseThisMac), .off)
        XCTAssertEqual(R.reduce(.offline, .choseThisMac), .off)
        XCTAssertEqual(R.reduce(.live, .choseHop), .live, "choosing it again changes nothing")
    }

    func testNothingHappensWhileTheProjectorIsOnThisMac() {
        for e: R.Event in [.joined, .connected, .disconnected, .failed, .byeFromDevice, .roomLost] {
            XCTAssertEqual(R.reduce(.off, e), .off)
        }
    }

    func testTheLinkComesUpDropsAndComesBack() {
        var l = R.Link.waiting
        l = R.reduce(l, .joined); XCTAssertEqual(l, .connecting)
        l = R.reduce(l, .connected); XCTAssertEqual(l, .live)
        l = R.reduce(l, .disconnected); XCTAssertEqual(l, .offline, "the console says Hop device offline")
        l = R.reduce(l, .joined); XCTAssertEqual(l, .connecting, "its page knocked or rejoined by itself")
        l = R.reduce(l, .connected); XCTAssertEqual(l, .live)
    }

    func testAFailedConnectionAndALeavingPageAreOffline() {
        XCTAssertEqual(R.reduce(.connecting, .failed), .offline)
        XCTAssertEqual(R.reduce(.live, .failed), .offline)
        XCTAssertEqual(R.reduce(.live, .byeFromDevice), .offline)
        XCTAssertEqual(R.reduce(.waiting, .byeFromDevice), .waiting, "nobody was in")
        XCTAssertEqual(R.reduce(.live, .roomLost), .offline)
        XCTAssertEqual(R.reduce(.offline, .connected), .live)
    }

    func testTheProjectorCountsAsOpenThroughABlip() {
        XCTAssertTrue(R.projectorIsOpen(windowOpen: true, link: .off))
        XCTAssertFalse(R.projectorIsOpen(windowOpen: false, link: .off))
        XCTAssertFalse(R.projectorIsOpen(windowOpen: false, link: .waiting))
        for l: R.Link in [.connecting, .live, .offline] { XCTAssertTrue(R.projectorIsOpen(windowOpen: false, link: l)) }
    }

    func testThePictureFlowsOnlyWhileLive() {
        XCTAssertTrue(R.feedsPicture(link: .live))
        for l: R.Link in [.off, .waiting, .connecting, .offline] { XCTAssertFalse(R.feedsPicture(link: l)) }
    }

    func testNeverBothPlaces() {
        XCTAssertTrue(R.windowMayOpen(place: .thisMac))
        XCTAssertTrue(R.windowMayOpen(place: .presenterLaptop), "a layout or the Views menu may open it; the place then becomes This Mac")
        XCTAssertFalse(R.windowMayOpen(place: .hopDevice))
    }

    func testAHopKnockIsShownOnlyWhileTheHopDeviceIsTheChoice() {
        XCTAssertEqual(R.answersHopKnock(place: .hopDevice), .show)
        XCTAssertEqual(R.answersHopKnock(place: .thisMac), .decline)
        XCTAssertEqual(R.answersHopKnock(place: .presenterLaptop), .decline)
    }

    func testWords() {
        XCTAssertEqual(R.statusLine(.offline), "Hop device offline")
        XCTAssertEqual(R.statusLine(.live), "Hop device connected")
        XCTAssertEqual(R.statusLine(.off), "")
        XCTAssertEqual(R.Place.allCases.map(\.title), ["Presenter\u{2019}s laptop", "This Mac", "Hop device"])
        XCTAssertEqual(R.sectionTitle, "Audience screen")
        XCTAssertEqual(R.wantsToProject, "Hop device wants to project")
        XCTAssertNotNil(R.detailLine(.offline)?.range(of: "recording is not affected"))
        XCTAssertEqual(R.buttonTitle(.live, compact: false), "Audience screen: hop device \u{00B7} live")
        XCTAssertEqual(R.link(origin: "https://x.example", teamCode: "123456"), "https://x.example/hop/#123456")
    }

    func testSendingIsCappedAt30() {
        XCTAssertTrue(R.shouldSend(now: 10, lastSent: nil))
        XCTAssertFalse(R.shouldSend(now: 10.01, lastSent: 10))
        XCTAssertTrue(R.shouldSend(now: 10.034, lastSent: 10))
        XCTAssertTrue(R.shouldSend(now: 11, lastSent: 10))
    }

    func testControlWords() {
        XCTAssertEqual(R.beat, #"{"type":"beat"}"#)
        XCTAssertEqual(R.hello(width: 1920, height: 1080), #"{"height":1080,"type":"hello","width":1920}"#)
        XCTAssertTrue(R.isHello(#"{"type":"hello"}"#))
        XCTAssertFalse(R.isHello(#"{"type":"beat"}"#))
        XCTAssertFalse(R.isHello("nonsense"))
        XCTAssertGreaterThan(R.beatDeadAfter, R.beatEvery * 2)
    }

    // MARK: The service's signals

    private func data(_ s: String) -> Data { Data(s.utf8) }

    func testASignalFromTheHopDeviceIsMarkedAndAPresenterOneIsNot() {
        let hop = StageSignalRules.decode(data(#"{"seq":2,"to":"host","from":"hop","type":"offer","data":{"sdp":"v=0"}}"#))
        XCTAssertEqual(hop?.from, .hop)
        XCTAssertEqual(hop?.payload, .offer(sdp: "v=0"))
        let pres = StageSignalRules.decode(data(#"{"seq":3,"to":"host","type":"offer","data":{"sdp":"v=0"}}"#))
        XCTAssertEqual(pres?.from, .presenter)
        XCTAssertEqual(StageSignalRules.decode(data(#"{"seq":4,"to":"host","from":"hop","type":"bye","data":{}}"#))?.from, .hop)
        XCTAssertEqual(StageSignalRules.decode(data(#"{"seq":5,"to":"host","from":"hop","type":"joined","data":{}}"#))?.from, .hop)
    }

    func testAHopKnockCarriesItsKind() {
        let k = StageSignalRules.decode(data(#"{"seq":6,"to":"host","from":"hop","type":"knock","data":{"id":"k1","label":"Chrome on Windows","browser":"Chrome 131 on Windows","canPresent":false,"kind":"hop"}}"#))
        XCTAssertEqual(k?.payload, .knock(id: "k1", label: "Chrome on Windows", browser: "Chrome 131 on Windows", hop: true))
        XCTAssertEqual(k?.from, .hop)
        let p = StageSignalRules.decode(data(#"{"seq":7,"to":"host","type":"knock","data":{"id":"k2","label":"Maya"}}"#))
        XCTAssertEqual(p?.payload, .knock(id: "k2", label: "Maya"))
    }

    func testHopKnocksAndPresenterKnocksAreTwoLists() {
        var list = StageKnockRules.applying(.knock(id: "a", label: "Maya"), to: [])
        list = StageKnockRules.applying(.knock(id: "b", label: "Chrome on Windows", browser: "", hop: true), to: list)
        XCTAssertEqual(StageKnockRules.presenters(list).map(\.id), ["a"])
        XCTAssertEqual(StageKnockRules.hopDevices(list).map(\.id), ["b"])
        XCTAssertEqual(StageKnockRules.applying(.knockGone(id: "b"), to: list).map(\.id), ["a"])
    }

    func testTheHostsSignalsToTheHopDeviceAreAddressedToIt() throws {
        let hop = try JSONSerialization.jsonObject(with: StageSignalRules.encode(.answer(sdp: "v=0"), hop: true)) as? [String: Any]
        XCTAssertEqual(hop?["to"] as? String, "hop")
        let pres = try JSONSerialization.jsonObject(with: StageSignalRules.encode(.answer(sdp: "v=0"))) as? [String: Any]
        XCTAssertEqual(pres?["to"] as? String, "presenter")
    }

    func testTheKickBodyNamesTheHopDeviceAndWhy() throws {
        let o = try JSONSerialization.jsonObject(with: StageSignalRules.kickHopBody(reason: .ended)) as? [String: String]
        XCTAssertEqual(o, ["role": "hop", "reason": "ended"])
        let r = try JSONSerialization.jsonObject(with: StageSignalRules.kickHopBody(reason: .removed)) as? [String: String]
        XCTAssertEqual(r?["reason"], "removed")
    }

    func testTheHopRoleHasItsOwnLink() {
        XCTAssertEqual(QuestionsRules.TeamLinkRole.hop.link(teamCode: "123456"), HopRules.link(origin: QuestionsRules.serviceOrigin, teamCode: "123456"))
        XCTAssertEqual(QuestionsRules.TeamLinkRole.allCases, [.presenter], "the code banner has the one button")
    }

    func testThePlaceIsRememberedAndTheDefaultIsThePresentersLaptop() {
        XCTAssertEqual(R.Place.restore(nil), .presenterLaptop)
        XCTAssertEqual(R.Place.restore("junk"), .presenterLaptop)
        for p in R.Place.allCases { XCTAssertEqual(R.Place.restore(p.rawValue), p) }
        XCTAssertEqual(R.initialLink(place: .hopDevice), .waiting, "restored: waits for its page to knock again")
        XCTAssertEqual(R.initialLink(place: .thisMac), .off)
        XCTAssertEqual(R.initialLink(place: .presenterLaptop), .off)
    }

    func testOnlyThePresentersLaptopKeepsTheGuidedFlow() {
        XCTAssertFalse(R.Place.presenterLaptop.presenterSharesOnly)
        XCTAssertTrue(R.Place.thisMac.presenterSharesOnly)
        XCTAssertTrue(R.Place.hopDevice.presenterSharesOnly)
        for p in R.Place.allCases { XCTAssertFalse(p.help.isEmpty); XCTAssertLessThanOrEqual(p.help.split(separator: " ").count, 8) }
    }

    func testAStillPictureIsSentAgainEverySecond() {
        XCTAssertTrue(R.keepAliveDue(now: 5, lastSent: nil), "nothing sent yet")
        XCTAssertFalse(R.keepAliveDue(now: 5.5, lastSent: 5))
        XCTAssertTrue(R.keepAliveDue(now: 6, lastSent: 5))
        XCTAssertTrue(R.keepAliveDue(now: 60, lastSent: 5))
    }

    func testThePageCanAskForAFreshFrame() {
        XCTAssertTrue(R.isFrameRequest(R.frameRequest))
        XCTAssertTrue(R.isFrameRequest(#"{"type":"frame"}"#))
        XCTAssertFalse(R.isFrameRequest(#"{"type":"hello"}"#))
        XCTAssertFalse(R.isFrameRequest("junk"))
        XCTAssertTrue(R.isHello(#"{"type":"hello","page":"hop"}"#))
        XCTAssertFalse(R.isHello(R.frameRequest))
    }

    func testALateJoinedDoesNotKillTheConnectionBeingBuilt() {
        XCTAssertEqual(R.joinedAction(peerHasOffer: true), .keep)
        XCTAssertEqual(R.joinedAction(peerHasOffer: false), .restart)
    }

    func testTheOutboundLineSaysWhetherAnythingWasEncoded() {
        var now = R.OutboundSample(frames: 12, framesEncoded: 12, bytes: 600_000, width: 1920, height: 1080, codec: "video/H264", encoder: "VideoToolbox", limit: "none")
        var before = now; before.framesEncoded = 0; before.frames = 0; before.bytes = 0
        let line = R.outboundLine(now, before: before, seconds: 6, framesFed: 14, framesDropped: 2)
        XCTAssertTrue(line.contains("sent 1920x1080@2 800 kbps"), line)
        XCTAssertTrue(line.contains("video/H264") && line.contains("encoder VideoToolbox"), line)
        XCTAssertFalse(line.contains("limited"), line)
        XCTAssertFalse(line.contains("NO FRAME"), line)
        now.framesEncoded = 0; now.limit = "bandwidth"
        let dead = R.outboundLine(now, before: nil, seconds: 6, framesFed: 0, framesDropped: 0)
        XCTAssertTrue(dead.contains("NO FRAME ENCODED YET") && dead.contains("limited by bandwidth"), dead)
    }
}
