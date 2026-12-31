import XCTest

final class RoomScreenChoiceTests: XCTestCase {
    private typealias R = RoomScreenChoice

    func testDisplayState() {
        XCTAssertEqual(R.DisplayState(displays: 2, mirrored: false), .ready)
        XCTAssertEqual(R.DisplayState(displays: 1, mirrored: false), .none)
        XCTAssertEqual(R.DisplayState(displays: 1, mirrored: true), .mirrored)
        XCTAssertEqual(R.DisplayState(displays: 2, mirrored: true), .mirrored)
    }

    func testThePresentersLaptopKeepsTheOldFlow() {
        let f = R.capsFacts(place: .presenterLaptop, open: false, display: .ready, waiting: false)
        XCTAssertFalse(f.projector); XCTAssertNil(f.reason)
    }

    func testThisMacAlwaysAsksForShareOnlyAndSaysWhyItIsNotShowing() {
        XCTAssertEqual(R.capsFacts(place: .thisMac, open: true, display: .ready, waiting: false).projector, true)
        XCTAssertNil(R.capsFacts(place: .thisMac, open: true, display: .ready, waiting: false).reason)
        for d: R.DisplayState in [.none, .mirrored] {
            let f = R.capsFacts(place: .thisMac, open: false, display: d, waiting: false)
            XCTAssertTrue(f.projector, "no display must not send the presenter to the HDMI steps"); XCTAssertEqual(f.reason, .noDisplay)
        }
        XCTAssertEqual(R.capsFacts(place: .thisMac, open: false, display: .ready, waiting: true).reason, .noDisplay)
        XCTAssertEqual(R.capsFacts(place: .thisMac, open: false, display: .ready, waiting: false).reason, .off, "the host hid it")
    }

    func testTheHopDeviceAlwaysAsksForShareOnly() {
        XCTAssertNil(R.capsFacts(place: .hopDevice, open: true, display: .none, waiting: false).reason)
        let f = R.capsFacts(place: .hopDevice, open: false, display: .none, waiting: false)
        XCTAssertTrue(f.projector); XCTAssertEqual(f.reason, .noDisplay)
    }

    func testCapsWordsCarryTheReason() {
        let off = StageControlWords.capsAsking(fps: 30, projector: true, reason: "off")
        XCTAssertTrue(off.contains(#""projector":true"#) && off.contains(#""reason":"off""#))
        let nd = StageControlWords.capsAsking(fps: 30, projector: true, reason: "noDisplay")
        XCTAssertTrue(nd.contains(#""reason":"noDisplay""#))
        XCTAssertFalse(StageControlWords.capsAsking(fps: 30, projector: false, reason: "off").contains("reason"))
    }

    func testAWindowOpenedByHandMovesTheLaptopChoiceToThisMac() {
        XCTAssertEqual(R.placeWhenWindowOpens(place: .presenterLaptop, windowOpen: true), .thisMac)
        XCTAssertEqual(R.placeWhenWindowOpens(place: .presenterLaptop, windowOpen: false), .presenterLaptop)
        XCTAssertEqual(R.placeWhenWindowOpens(place: .hopDevice, windowOpen: true), .hopDevice)
        XCTAssertEqual(R.placeWhenWindowOpens(place: .thisMac, windowOpen: true), .thisMac)
    }

    func testTheCardNote() {
        XCTAssertNil(R.cardNote(place: .presenterLaptop, display: .none, windowOpen: false))
        XCTAssertNil(R.cardNote(place: .hopDevice, display: .none, windowOpen: false))
        XCTAssertEqual(R.cardNote(place: .thisMac, display: .none, windowOpen: false), R.CardNote(text: "No second screen found.", offersHop: true))
        XCTAssertEqual(R.cardNote(place: .thisMac, display: .mirrored, windowOpen: false)?.text, "Set the screen to extended, not mirrored.")
        XCTAssertEqual(R.cardNote(place: .thisMac, display: .mirrored, windowOpen: false)?.offersHop, true)
        XCTAssertNil(R.cardNote(place: .thisMac, display: .ready, windowOpen: false))
        XCTAssertEqual(R.cardNote(place: .thisMac, display: .ready, windowOpen: true)?.offersHop, false)
    }

    func testChoosingThisMacOpensTheWindowOnlyWithAUsableDisplay() {
        XCTAssertTrue(R.opensOnChoosing(place: .thisMac, display: .ready, windowOpen: false))
        XCTAssertFalse(R.opensOnChoosing(place: .thisMac, display: .none, windowOpen: false))
        XCTAssertFalse(R.opensOnChoosing(place: .thisMac, display: .mirrored, windowOpen: false))
        XCTAssertFalse(R.opensOnChoosing(place: .thisMac, display: .ready, windowOpen: true))
        XCTAssertFalse(R.opensOnChoosing(place: .thisMac, display: .ready, windowOpen: false, roomPlaces: true),
                       "an open room puts it on the chosen display, not the first second one")
        XCTAssertFalse(R.opensOnChoosing(place: .hopDevice, display: .ready, windowOpen: false))
        XCTAssertFalse(R.opensOnChoosing(place: .presenterLaptop, display: .ready, windowOpen: false))
    }

    func testTheBar() {
        let laptop = R.bar(place: .presenterLaptop, windowOpen: false, display: .none, link: .off)
        XCTAssertEqual(laptop.title, "Audience screen: presenter\u{2019}s laptop"); XCTAssertTrue(laptop.isLabel); XCTAssertFalse(laptop.enabled)
        let hop = R.bar(place: .hopDevice, windowOpen: false, display: .none, link: .live)
        XCTAssertEqual(hop.title, "Audience screen: hop device \u{00B7} live"); XCTAssertTrue(hop.isLabel); XCTAssertTrue(hop.lit)
        XCTAssertEqual(hop.compactTitle, "Audience screen: hop \u{00B7} live")
        let off = R.bar(place: .thisMac, windowOpen: false, display: .ready, link: .off)
        XCTAssertTrue(off.enabled); XCTAssertFalse(off.isLabel); XCTAssertEqual(off.title, "Audience screen: this Mac \u{00B7} off")
        let on = R.bar(place: .thisMac, windowOpen: true, display: .ready, link: .off, displayName: "DELL")
        XCTAssertTrue(on.enabled && on.lit); XCTAssertEqual(on.title, "Audience screen: this Mac \u{00B7} on \u{00B7} DELL"); XCTAssertEqual(on.compactTitle, "Audience screen: on")
        for d: R.DisplayState in [.none, .mirrored] {
            let b = R.bar(place: .thisMac, windowOpen: false, display: d, link: .off)
            XCTAssertTrue(b.isLabel, "never a dead faded button"); XCTAssertFalse(b.enabled)
        }
    }

    func testTheAudienceCodeWordsLiveInTheQuestionsRules() {
        XCTAssertEqual(QuestionsRules.audienceQRButton, "Audience QR")
        XCTAssertEqual(QuestionsRules.joinLink(code: "588626"), QuestionsRules.serviceOrigin + "/ask/#588626")
    }

    // S29: the mode is the choice alone, never whether the Projector or hop device is showing right now
    func testTheModeFollowsTheChoiceAlone() {
        XCTAssertEqual(R.mode(place: .presenterLaptop), .room)
        XCTAssertEqual(R.mode(place: .thisMac), .share)
        XCTAssertEqual(R.mode(place: .hopDevice), .share, "Hop device: share only, even before the hop page is in")
        XCTAssertEqual(R.Mode.share.rawValue, "share"); XCTAssertEqual(R.Mode.room.rawValue, "room")
    }

    func testCapsWordsCarryTheModeAndTheNumber() {
        let w = StageControlWords.capsAsking(fps: 30, projector: true, reason: "noDisplay", standby: nil, mode: "share", seq: 7)
        XCTAssertTrue(w.contains(#""mode":"share""#) && w.contains(#""seq":7"#) && w.contains(#""projector":true"#))
        let obj = (try? JSONSerialization.jsonObject(with: Data(w.utf8))) as? [String: Any]
        XCTAssertNotNil(obj, "still valid JSON")
        let old = StageControlWords.capsAsking(fps: 30)
        XCTAssertFalse(old.contains("mode") || old.contains("seq"), "an old caller says neither")
        XCTAssertFalse(StageControlWords.capsAsking(fps: 30, mode: "bogus").contains("mode"))
    }

    func testAnExplicitCapsAskIsAlwaysAnswered() {
        let a = CapsSnapshot(fps: 30, open: false, projector: true, reason: "noDisplay", standby: nil, mode: .share)
        XCTAssertTrue(StageCapsRules.shouldSend(last: nil, now: a, force: false), "the first caps goes")
        XCTAssertFalse(StageCapsRules.shouldSend(last: a, now: a, force: false), "nothing changed: not repeated")
        XCTAssertTrue(StageCapsRules.shouldSend(last: a, now: a, force: true), "the page asked: answered even though nothing changed")
        var b = a; b.mode = .room
        XCTAssertTrue(StageCapsRules.shouldSend(last: a, now: b, force: false), "a mode change is always said")
        XCTAssertEqual(StageCapsRules.why(last: nil, now: a, force: false), "first")
        XCTAssertEqual(StageCapsRules.why(last: nil, now: a, force: true), "page asked")
        XCTAssertEqual(StageCapsRules.why(last: a, now: a, force: true), "page asked")
        XCTAssertEqual(StageCapsRules.why(last: a, now: b, force: false), "mode share -> room")
        var c = a; c.fps = 60
        XCTAssertEqual(StageCapsRules.why(last: a, now: c, force: false), "changed")
    }

    func testTheServiceHearsTheMode() {
        XCTAssertEqual(String(data: StageSignalRules.modeBody(.share), encoding: .utf8), #"{"mode":"share"}"#)
        XCTAssertEqual(String(data: StageSignalRules.modeBody(.share, laptop: true), encoding: .utf8), #"{"laptop":true,"mode":"share"}"#)
        let admit = String(data: StageSignalRules.admitBody(id: "k", allow: true, mode: .share), encoding: .utf8) ?? ""
        XCTAssertTrue(admit.contains(#""mode":"share""#))
        XCTAssertFalse((String(data: StageSignalRules.admitBody(id: "k", allow: true), encoding: .utf8) ?? "").contains("mode"))
        let session = String(data: StageRecoveryRules.presenterBody(code: "123456", resume: true, mode: .room), encoding: .utf8) ?? ""
        XCTAssertTrue(session.contains(#""mode":"room""#) && session.contains(#""resume":true"#))
    }

    func testThePageAsksForCaps() {
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"capsPlease"}"#), .capsPlease)
    }
}
