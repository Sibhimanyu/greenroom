import XCTest

/// docs/specs/stage-cohost.md C2 to C7: the snapshot, the clock, what an action means, the invite and the words.
final class CoHostRulesTests: XCTestCase {
    private typealias R = CoHostRules

    private func input() -> R.Input {
        var i = R.Input()
        i.sessionName = "Maths"
        i.phase = .slides(current: 3, count: 12)
        i.code = "483920"
        i.knock = Knock(id: "k1", label: "Ravi")
        i.slideCards = OwnSlideRules.cards([.init(id: "s1", name: "Intro", file: "s1.png")], onAir: .init(id: "s1"))
        i.questions = [
            AudienceQuestion(id: "q1", text: "Old", name: "A", votes: 1, status: .new, created: "2026-01-01T10:00:00Z"),
            AudienceQuestion(id: "q2", text: "New", name: "B", votes: 0, status: .shown, created: "2026-01-01T11:00:00Z")]
        i.cameras = [StageConsoleRules.CameraTile(id: "c1", name: "FaceTime", symbol: "camera", on: true)]
        i.microphones = [(id: "m1", name: "Mic")]
        return i
    }

    // MARK: Snapshot

    func testTheHostsNameGoesToTheCrewOnlyWhenKnown() throws {
        XCTAssertEqual(AccountRules.hostName(.init(name: " Meera S ", email: "")), "Meera S")
        XCTAssertNil(AccountRules.hostName(.init(name: AccountRules.unknownName, email: "")))
        XCTAssertNil(AccountRules.hostName(nil))
    }

    func testSnapshotKnockCarriesTheBrowserLineOrNothing() {
        var i = input()
        i.knock = Knock(id: "k1", label: "Sibhi", browser: "Chrome 131 on macOS")
        XCTAssertEqual(R.snapshot(i, clock: nil, nowMs: 5, thumbs: [:]).presenter.knock, R.KnockRef(id: "k1", label: "Sibhi", browser: "Chrome 131 on macOS"))
        XCTAssertEqual(R.snapshot(input(), clock: nil, nowMs: 5, thumbs: [:]).presenter.knock?.browser, "")   // an old page: the web page hides the line
    }

    func testSnapshotMapsThePresenterAndSlideTargets() {
        let s = R.snapshot(input(), clock: nil, nowMs: 5, thumbs: [:])
        XCTAssertEqual(s.presenter.phase, "slides")
        XCTAssertEqual(s.presenter.slide, R.SlidePosition(current: 3, count: 12))
        XCTAssertEqual(s.presenter.prevTarget, 1)
        XCTAssertEqual(s.presenter.nextTarget, 3)
        XCTAssertEqual(s.presenter.knock?.id, "k1")
        XCTAssertEqual(s.presenter.tone, "live")
        XCTAssertEqual(s.questions.map(\.id), ["q2", "q1"], "newest first")
    }

    func testThumbsAreNamedOnlyOnceUploaded() {
        var i = input()
        i.slideCards = OwnSlideRules.cards([.init(id: "s1", name: "Intro", file: "s1.png")], onAir: nil)
        XCTAssertNil(R.snapshot(i, clock: nil, nowMs: 0, thumbs: [:]).slideCards[1].thumb)
        let s = R.snapshot(i, clock: nil, nowMs: 0, thumbs: ["slide-s1": 2])
        XCTAssertEqual(s.slideCards[1].thumb, "slide-s1")
        XCTAssertEqual(s.slideCards[1].thumbRev, 2)
    }

    func testJSONListsNullsAndEveryField() throws {
        let s = R.snapshot(input(), clock: nil, nowMs: 5, thumbs: [:])
        let body = try XCTUnwrap(R.encode(s, rev: 7))
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(obj["rev"] as? Int, 7)
        let state = try XCTUnwrap(obj["state"] as? [String: Any])
        XCTAssertTrue(state["takeStartedAt"] is NSNull)
        XCTAssertTrue(state["endAsk"] is NSNull)
        XCTAssertEqual(state["pausedTotalMs"] as? Int, 0)
        XCTAssertNotNil(state["projector"])
        let clip = try XCTUnwrap(state["clip"] as? [String: Any])
        XCTAssertEqual(clip["available"] as? Bool, true)
        XCTAssertTrue(clip["reason"] is NSNull)
    }

    func testALongListStaysUnderTheServersLimit() throws {
        var i = input()
        i.questions = (0..<300).map { AudienceQuestion(id: "q\($0)", text: String(repeating: "x", count: 900), name: "N", votes: 0, status: .new, created: String(format: "2026-01-01T10:%02d:00Z", $0 % 60)) }
        let s = R.snapshot(i, clock: nil, nowMs: 0, thumbs: [:])
        XCTAssertEqual(s.questions.count, 100)
        let body = try XCTUnwrap(R.encode(s, rev: 1))
        XCTAssertLessThanOrEqual(body.count, 64 * 1024)
    }

    func testTheClockReadingIsNotAChange() {
        let a = R.snapshot(input(), clock: nil, nowMs: 1, thumbs: [:])
        let b = R.snapshot(input(), clock: nil, nowMs: 999, thumbs: [:])
        XCTAssertTrue(a.sameAs(b))
        var i = input(); i.recording = true
        XCTAssertFalse(a.sameAs(R.snapshot(i, clock: nil, nowMs: 1, thumbs: [:])))
    }

    func testThumbKeysAreSafe() {
        XCTAssertEqual(R.thumbKey("layout", "side by.side"), "layout-side_by_side")
        XCTAssertLessThanOrEqual(R.thumbKey("slide", String(repeating: "a", count: 100)).count, 64)
    }

    // MARK: Clock

    func testTakeClockHoldsSteadyAndMovesOnPause() {
        let first = R.takeClock(previous: nil, nowMs: 100_000, elapsedMs: 10_000, paused: false)
        XCTAssertEqual(first, R.TakeClock(startedAt: 90_000, pausedAt: nil))
        let later = R.takeClock(previous: first, nowMs: 130_100, elapsedMs: 40_000, paused: false)
        XCTAssertEqual(later, first, "a small drift keeps the start")
        let paused = R.takeClock(previous: later, nowMs: 140_000, elapsedMs: 50_000, paused: true)
        XCTAssertEqual(paused, R.TakeClock(startedAt: 90_000, pausedAt: 140_000))
        XCTAssertEqual(R.takeClock(previous: paused, nowMs: 200_000, elapsedMs: 50_000, paused: true), paused)
        let resumed = R.takeClock(previous: paused, nowMs: 210_000, elapsedMs: 50_000, paused: false)
        XCTAssertEqual(resumed, R.TakeClock(startedAt: 160_000, pausedAt: nil))
        XCTAssertNil(R.takeClock(previous: resumed, nowMs: 1, elapsedMs: nil, paused: false))
    }

    // MARK: Actions

    func testDecodeUsesTheWireNames() {
        XCTAssertEqual(R.decode(type: "question", args: ["action": "answered", "questionId": "q1"]), .command(.question(.answered, "q1")))
        XCTAssertEqual(R.decode(type: "toggleCamera", args: ["cameraId": "c1"]), .command(.toggleCamera("c1")))
        XCTAssertEqual(R.decode(type: "pickMic", args: ["micId": ""]), .command(.pickMic("")))
        XCTAssertEqual(R.decode(type: "goToSlide", args: ["to": 4]), .command(.goToSlide(4)))
        XCTAssertEqual(R.decode(type: "allowKnock", args: ["knockId": "k"]), .command(.allowKnock("k")))
        XCTAssertEqual(R.decode(type: "removeSlide", args: ["slideId": "s"]), .command(.removeSlide("s")))
        XCTAssertEqual(R.decode(type: "removePresenter", args: [:]), .command(.removePresenter(nil)))
        XCTAssertEqual(CoHostRules.Command.removePresenter(nil).logName, "remove the presenter")
        XCTAssertEqual(R.decode(type: "note", args: ["text": "  hi "]), .command(.note("hi")))
        XCTAssertEqual(R.decode(type: "record", args: [:]), .command(.record))
    }

    func testClipTakesOneTwoOrFiveMinutesAndNothingElse() {
        for m in [1, 2, 5] { XCTAssertEqual(R.decode(type: "clip", args: ["minutes": m]), .command(.clip(m))) }
        for bad: Any in [0, 6, 10, -1, "2", 2.5, true] { XCTAssertEqual(R.decode(type: "clip", args: ["minutes": bad]), .refused(R.badArgumentsError), "\(bad)") }
        XCTAssertEqual(R.decode(type: "clip", args: [:]), .refused(R.badArgumentsError))
        // Straight from JSON: `true` is not 1 minute.
        let json = try? JSONSerialization.jsonObject(with: Data(#"{"minutes":true}"#.utf8)) as? [String: Any]
        XCTAssertEqual(R.decode(type: "clip", args: json ?? [:]), .refused(R.badArgumentsError))
        let two = try? JSONSerialization.jsonObject(with: Data(#"{"minutes":2}"#.utf8)) as? [String: Any]
        XCTAssertEqual(R.decode(type: "clip", args: two ?? [:]), .command(.clip(2)))
        XCTAssertEqual(R.Command.clip(2).logName, "clip the last 2 min")
        // The add-marker action is gone: the Mac no longer knows it.
        XCTAssertEqual(R.decode(type: "markMoment", args: [:]), .refused(R.unknownActionError))
    }

    func testClipIsRefusedWithTheReasonWhenItCannotWork() {
        var i = input()
        XCTAssertNil(R.check(.clip(2), against: R.snapshot(i, clock: nil, nowMs: 0, thumbs: [:])))
        i.clip = ClipRules.availability(hasSession: true, recording: false, bufferArmed: false)
        let s = R.snapshot(i, clock: nil, nowMs: 0, thumbs: [:])
        XCTAssertEqual(R.check(.clip(2), against: s), ClipRules.bufferOffReason)
        XCTAssertEqual(s.clip, R.Clip(available: false, reason: ClipRules.bufferOffReason))
    }

    func testBadAndMacOnlyActionsAreRefusedWithWords() {
        XCTAssertEqual(R.decode(type: "addCamera", args: [:]), .refused(R.macOnlyError))
        XCTAssertEqual(R.decode(type: "commitNote", args: [:]), .refused(R.macOnlyError))
        XCTAssertEqual(R.decode(type: "question", args: ["action": "nuke", "questionId": "q"]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "setJoinCard", args: [:]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "dance", args: [:]), .refused(R.unknownActionError))
    }

    func testCheckReadsTheSnapshot() {
        let s = R.snapshot(input(), clock: nil, nowMs: 0, thumbs: [:])
        XCTAssertNil(R.check(.question(.show, "q1"), against: s))
        XCTAssertNotNil(R.check(.question(.show, "zz"), against: s))
        XCTAssertNil(R.check(.allowKnock("k1"), against: s))
        XCTAssertNotNil(R.check(.allowKnock("other"), against: s))
        XCTAssertNil(R.check(.goToSlide(11), against: s))
        XCTAssertNotNil(R.check(.goToSlide(12), against: s))
        XCTAssertNotNil(R.check(.pickLayout("custom"), against: s))
        XCTAssertNil(R.check(.pickMic(""), against: s))
        XCTAssertNil(R.check(.pickSlide(OwnSlideRules.presenterID), against: s))
        XCTAssertNotNil(R.check(.removeSlide(OwnSlideRules.presenterID), against: s))
        XCTAssertNil(R.check(.record, against: s))
    }

    func testStaleActionsAreRefusedEvenWithAWrongMacClock() {
        var skew = R.ClockSkew()
        // The Mac's clock is 5 minutes ahead; a fresh action still counts as fresh.
        skew.observe(macNow: 1_300_000, serverAt: 1_000_000)
        XCTAssertFalse(skew.isStale(macNow: 1_310_000, serverAt: 1_010_000))
        XCTAssertTrue(skew.isStale(macNow: 1_340_000, serverAt: 1_000_000))
    }

    func testLogAndNoteWords() {
        XCTAssertEqual(R.logLine(name: "Ravi", command: .record), "Co-host Ravi: record")
        XCTAssertEqual(R.logLine(name: "Ravi", command: .goToSlide(2)), "Co-host Ravi: go to slide 3")
        XCTAssertEqual(R.noteText(name: "Ravi", text: "hello"), "Ravi (co-host): hello")
    }

    // MARK: Events

    func testHostEventsDecode() throws {
        let knock = #"{"seq":4,"type":"knock","data":{"id":"a","label":"Ravi · phone","name":"Ravi","kind":"phone"},"at":10}"#
        let e = try XCTUnwrap(R.decodeHostEvent(Data(knock.utf8)))
        XCTAssertEqual(e.seq, 4)
        XCTAssertEqual(e.payload, .knock(R.Request(id: "a", label: "Ravi \u{00B7} phone", name: "Ravi", kind: "phone")))
        let action = #"{"seq":5,"type":"action","data":{"id":"x1","rev":3,"type":"toggleCamera","cameraId":"c1","from":{"id":"p","name":"Ravi"},"at":99},"at":99}"#
        let a = try XCTUnwrap(R.decodeHostEvent(Data(action.utf8)))
        guard case .action(let incoming) = a.payload else { return XCTFail("not an action") }
        XCTAssertEqual(incoming.fromName, "Ravi")
        XCTAssertEqual(incoming.at, 99)
        XCTAssertEqual(incoming.decoded, .command(.toggleCamera("c1")))
        let w = try XCTUnwrap(R.decodeHostEvent(Data(#"{"seq":6,"type":"watching","data":{"count":2},"at":1}"#.utf8)))
        XCTAssertEqual(w.payload, .watching(2))
    }

    func testPollAndListingDecode() {
        let poll = #"{"events":[{"seq":1,"type":"watching","data":{"count":1},"at":1}],"last":1}"#
        let p = R.decodePoll(Data(poll.utf8))
        XCTAssertEqual(p.events.count, 1)
        XCTAssertEqual(p.last, 1)
        let list = #"{"cohosts":[{"id":"c","name":"Ravi","kind":"phone","label":"Ravi · phone","connected":true}],"knocks":[{"id":"k","label":"Sam · desktop","name":"Sam","kind":"desktop"}],"watching":1}"#
        let l = R.decodeListing(Data(list.utf8))
        XCTAssertEqual(l?.people.first?.label, "Ravi \u{00B7} phone")
        XCTAssertEqual(l?.requests.first?.name, "Sam")
        XCTAssertEqual(l?.watching, 1)
    }

    func testKnockListKeepsOrderAndCap() {
        var list: [R.Request] = []
        for n in 0..<7 { list = R.applying(.knock(R.Request(id: "\(n)", label: "x", name: "x", kind: "phone")), to: list) }
        XCTAssertEqual(list.count, 5)
        XCTAssertEqual(R.applying(.knockGone("0"), to: list).count, 4)
    }

    // MARK: Invite, addresses, levels, uploads

    func testRoomRules() {
        XCTAssertEqual(R.openOutcome(status: 200), .ready)
        XCTAssertEqual(R.openOutcome(status: 403), .retry)
        XCTAssertEqual(R.openOutcome(status: 0), .retry)
        XCTAssertTrue(R.runs(sessionUp: true, questionsStarted: true, hasRoom: true))
        XCTAssertFalse(R.runs(sessionUp: true, questionsStarted: false, hasRoom: true))
        XCTAssertFalse(R.runs(sessionUp: false, questionsStarted: true, hasRoom: true))
        XCTAssertEqual(R.decode(type: "addQuestion", args: ["text": "  Why now? "]), .command(.addQuestion("Why now?")))
        XCTAssertEqual(R.decode(type: "setEveryoneSees", args: ["on": true]), .command(.setEveryoneSees(true)))
        XCTAssertEqual(R.decode(type: "setEveryoneSees", args: ["on": "yes"]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "replyQuestion", args: ["questionId": "7", "text": " ok "]), .command(.replyQuestion("7", "ok")))
        XCTAssertEqual(R.decode(type: "replyQuestion", args: ["questionId": "7", "text": ""]), .command(.replyQuestion("7", "")))
        XCTAssertEqual(R.decode(type: "replyQuestion", args: ["text": "x"]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "editQuestion", args: ["questionId": "7", "text": " Fixed   words "]), .command(.editQuestion("7", "Fixed words")))
        XCTAssertEqual(R.decode(type: "editQuestion", args: ["questionId": "7", "text": "  "]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "editQuestion", args: ["questionId": "7", "text": String(repeating: "a", count: 281)]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "editQuestion", args: ["text": "x"]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "addQuestion", args: ["text": "   "]), .refused(R.badArgumentsError))
        XCTAssertEqual(R.decode(type: "addQuestion", args: ["text": String(repeating: "a", count: 281)]), .refused(R.badArgumentsError))
    }

    func testURLs() {
        let u = R.url(origin: "https://h.example/", code: "483920", path: ["host", "stream"], query: [("after", "3")])
        XCTAssertEqual(u?.absoluteString, "https://h.example/api/cohost/483920/host/stream?after=3")
    }

    func testLevelsOnlyWhenTheyChange() throws {
        let first = try XCTUnwrap(R.levelsBody(microphone: 0.4249, macSound: nil, previous: nil))
        let levels = (try XCTUnwrap(JSONSerialization.jsonObject(with: first) as? [String: Any]))["levels"] as? [String: Double]
        XCTAssertEqual(levels?["microphone"] ?? 0, 0.42, accuracy: 0.0001)
        XCTAssertNil(R.levelsBody(microphone: 0.42, macSound: nil, previous: (0.42, nil)))
        XCTAssertNotNil(R.levelsBody(microphone: 0.5, macSound: 0.1, previous: (0.42, nil)))
    }

    func testUploadsNeedAUsableKind() {
        XCTAssertEqual(R.uploadExtension(name: "Deck.PDF", mime: "application/pdf"), "pdf")
        XCTAssertEqual(R.uploadExtension(name: "photo", mime: "image/heic"), "heic")
        XCTAssertNil(R.uploadExtension(name: "a.gif", mime: "image/gif"))
        XCTAssertEqual(R.uploadFileName(uploadId: "abcdefghijklmnop", name: "My/slide.png", ext: "png"), "abcdefghijkl-My_slide.png")
    }

    func testPanelWords() {
        XCTAssertEqual(R.knockLine("Ravi \u{00B7} phone"), "Ravi \u{00B7} phone wants to co-host")
        let full = #"{"error":"Three co-hosts are already in. Remove one first."}"#
        XCTAssertEqual(R.problemText(status: 409, data: Data(full.utf8)), "Three co-hosts are already in. Remove one first.")
        XCTAssertEqual(R.problemText(status: 500, data: Data()), R.didNotGoThrough)
    }

    func testPresenterStatsKeepsSizeAndRateOnly() {
        XCTAssertEqual(CoHostRules.presenterStats("1920\u{00D7}1080 \u{00B7} 30 fps \u{00B7} 4.2 Mbps \u{00B7} steady"), "1920\u{00D7}1080 \u{00B7} 30 fps")
        XCTAssertNil(CoHostRules.presenterStats("Slide 3 of 12"))
        XCTAssertNil(CoHostRules.presenterStats(nil))
    }

    func testOnlyTheHostEndsTheSession() {
        XCTAssertEqual(CoHostRules.decode(type: "end", args: [:]), .refused("Only the host can end the session."))
        XCTAssertEqual(CoHostRules.decode(type: "stopRecording", args: [:]), .command(.stopRecording), "a co-host still stops a recording")
    }

    // MARK: The presenter's live thumbnail

    private func step(wanted: Bool = true, picture: Bool = true, have: Bool = true, seq: UInt64 = 2, last: UInt64? = 1, lastAt: TimeInterval? = 0,
                      now: TimeInterval = 10) -> R.PresenterThumbStep {
        R.presenterThumbStep(wanted: wanted, hasPicture: picture, haveThumb: have, seq: seq, lastSeq: last, lastAt: lastAt, now: now)
    }

    func testPresenterThumbMakesOnlyWhenWantedChangedAndDue() {
        XCTAssertEqual(step(), .make)
        XCTAssertEqual(step(wanted: false), .wait, "no console and no co-host: no work")
        XCTAssertEqual(step(seq: 1), .wait, "the picture did not change")
        XCTAssertEqual(step(lastAt: 8, now: 10), .wait, "changed, but a thumbnail was made less than 3 s ago")
        XCTAssertEqual(step(lastAt: 7, now: 10), .make)
    }

    func testPresenterThumbFirstOneIsMadeAtOnce() {
        XCTAssertEqual(step(have: false, last: nil, lastAt: nil, now: 0.5), .make)
        XCTAssertEqual(step(have: false, seq: 1, last: 1, lastAt: 9.9, now: 10), .make, "no thumbnail yet: not held back by the cadence")
    }

    func testPresenterThumbClearsWhenThePictureGoes() {
        XCTAssertEqual(step(picture: false), .clear)
        XCTAssertEqual(step(picture: false, have: false), .wait)
        XCTAssertEqual(step(wanted: false, picture: false), .wait)
    }

    func testPresenterThumbRidesTheSnapshotOnThePresenterCard() {
        let key = R.presenterThumbKey
        XCTAssertEqual(key, "slide-presenter")
        XCTAssertEqual(R.thumbWidth, 320)
        var i = input(); i.presenterConnected = true
        let with = R.snapshot(i, clock: nil, nowMs: 5, thumbs: [key: 4])
        let card = with.slideCards.first { $0.isPresenter }
        XCTAssertEqual(card?.thumb, key)
        XCTAssertEqual(card?.thumbRev, 4)
        let without = R.snapshot(i, clock: nil, nowMs: 5, thumbs: [:])
        XCTAssertNil(without.slideCards.first { $0.isPresenter }?.thumb)
        XCTAssertFalse(with.sameAs(R.snapshot(i, clock: nil, nowMs: 5, thumbs: [key: 5])), "a new revision is a new snapshot")
    }

    func testPresenterCardCarriesThePersonsNameAndOnAirForTheServer() throws {
        var i = input()
        i.slideCards = [.init(id: "presenter", title: "Presenter\u{2019}s screen", onAir: true, isPresenter: true, person: "Asha"),
                        .init(id: "s1", title: "Slide 1", onAir: false)]
        let snap = R.snapshot(i, clock: nil, nowMs: 5, thumbs: [:])
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snap)) as? [String: Any]
        let cards = try XCTUnwrap(json?["slideCards"] as? [[String: Any]])
        XCTAssertEqual(cards[0]["name"] as? String, "Asha")
        XCTAssertEqual(cards[0]["onAir"] as? Bool, true)
        XCTAssertEqual(cards[0]["isPresenter"] as? Bool, true)
        XCTAssertNil(cards[1]["name"], "a slide has no person")
    }

    /// Closing a room: helpers must never be shown the same run without the room before they hear it ended.
    func testARunThatShowedARoomSaysNothingOnceTheRoomIsGone() {
        var input = CoHostRules.Input()
        XCTAssertFalse(CoHostRules.holdsBack(input, roomTold: false), "an everyday session is told as ever")
        XCTAssertTrue(CoHostRules.holdsBack(input, roomTold: true))
        input.room = true
        XCTAssertFalse(CoHostRules.holdsBack(input, roomTold: true))
    }
}

/// Live safety LS4: one ack per action, retried; a repeated id runs nothing.
/// Day 29 (plans/rooms/briefs/day-29-operator-picture.md): a room\u{2019}s operators look at the recording\u{2019}s picture or the
/// audience screen\u{2019}s, and the Mac sends only what somebody looks at.
final class CoHostPictureTests: XCTestCase {
    private typealias R = CoHostRules

    func testTheAudienceScreenIsOfferedOnlyWhileThisMacDrawsIt() {
        XCTAssertEqual(R.previews(audienceDrawnHere: false), ["recording"])
        XCTAssertEqual(R.previews(audienceDrawnHere: true), ["recording", "audience"])
    }

    func testOnlyWhatSomebodyLooksAtIsSent() {
        XCTAssertEqual(R.picturesToSend(asked: nil, audienceDrawnHere: true), ["recording"], "an older service")
        XCTAssertEqual(R.picturesToSend(asked: [], audienceDrawnHere: true), [])
        XCTAssertEqual(R.picturesToSend(asked: ["audience"], audienceDrawnHere: true), ["audience"])
        XCTAssertEqual(R.picturesToSend(asked: ["audience", "recording"], audienceDrawnHere: true), ["recording", "audience"])
        XCTAssertEqual(R.picturesToSend(asked: ["audience"], audienceDrawnHere: false), [], "the screen went, or a laptop has it")
        XCTAssertEqual(R.picturesToSend(asked: ["mine"], audienceDrawnHere: true), [])
    }

    func testTheServiceSaysWhatIsLookedAt() throws {
        let watching = try XCTUnwrap(R.decodeHostEvent(Data(#"{"seq":6,"type":"watching","data":{"count":2,"pictures":["audience"]},"at":1}"#.utf8)))
        XCTAssertEqual(watching.payload, .watching(2))
        XCTAssertEqual(watching.pictures, ["audience"])
        let older = try XCTUnwrap(R.decodeHostEvent(Data(#"{"seq":7,"type":"watching","data":{"count":1},"at":1}"#.utf8)))
        XCTAssertNil(older.pictures)
        XCTAssertEqual(R.decodeListing(Data(#"{"watching":1,"pictures":[]}"#.utf8))?.pictures, [])
        XCTAssertNil(R.decodeListing(Data(#"{"watching":1}"#.utf8))?.pictures)
    }
}

final class CoHostAckTests: XCTestCase {
    private typealias R = CoHostRules

    @MainActor
    func testADroppedAckIsSentAgain() async {
        var answers: [Int?] = [nil, 503, 200], waited: [TimeInterval] = []
        var sends = 0
        let taken = await R.deliverAck(send: { sends += 1; return answers.removeFirst() }, wait: { waited.append($0) }, sameSession: { true })
        XCTAssertTrue(taken)
        XCTAssertEqual(sends, 3)
        XCTAssertEqual(waited, [1, 2])
    }

    @MainActor
    func testTheRetriesEndAndNeverCrossSessions() async {
        var sends = 0
        let taken = await R.deliverAck(send: { sends += 1; return nil }, wait: { _ in }, sameSession: { true })
        XCTAssertFalse(taken)
        XCTAssertEqual(sends, 4, "the first try and three more")
        sends = 0
        var same = true
        await R.deliverAck(send: { sends += 1; return nil }, wait: { _ in same = false }, sameSession: { same })
        XCTAssertEqual(sends, 1)
        sends = 0
        await R.deliverAck(send: { sends += 1; return 403 }, wait: { _ in }, sameSession: { true })
        XCTAssertEqual(sends, 1)
    }

    func testARepeatedIdRunsNothingAndGetsTheKeptAnswer() {
        var memory = R.ActionMemory()
        XCTAssertEqual(memory.arrive("a"), .run)
        XCTAssertEqual(memory.arrive("a"), .running)
        let answer = Data(#"{"id":"a","ok":true}"#.utf8)
        memory.finish("a", answer: answer)
        XCTAssertEqual(memory.arrive("a"), .answered(answer))
        for i in 0..<400 { _ = memory.arrive("n\(i)") }
        XCTAssertEqual(memory.arrive("a"), .run, "kept for the last few hundred only")
    }
}

/// Live safety LS7: End session is delivered.
@MainActor
final class PendingCloseTests: XCTestCase {
    private typealias R = PendingCloseRules

    private final class World {
        var stored = ""
        var now = Date(timeIntervalSince1970: 1_000_000)
        var closeAnswers: [Int?] = []
        var saves: [Bool] = []
        var closes = 0, saved = 0
    }

    private func queue(_ world: World) -> PendingCloseQueue {
        PendingCloseQueue(stored: world.stored, write: { world.stored = $0 },
                          close: { _ in world.closes += 1; return world.closeAnswers.isEmpty ? nil : world.closeAnswers.removeFirst() },
                          save: { _ in world.saved += 1; return world.saves.isEmpty ? false : world.saves.removeFirst() },
                          now: { world.now }, wait: { _ in try? await Task.sleep(nanoseconds: 3_600_000_000_000) })
    }

    private func item(_ world: World, save: Bool = false) -> R.Item {
        R.Item(code: "ABC234", hostKey: "k", at: world.now,
               save: save ? R.Save(title: "T", started: world.now, ended: world.now, crew: [["Sam", "operator"]], recording: nil, session: nil, account: "a@b.c") : nil)
    }

    func testAnUnreachedCloseSurvivesARelaunchAndEndsWhenTheServiceAnswers() async {
        let world = World()
        let first = queue(world)
        first.add(item(world))
        first.report(code: "ABC234", closeStatus: nil, saved: false)   // offline at End session
        XCTAssertFalse(world.stored.isEmpty)
        let next = queue(world)   // the next launch
        world.closeAnswers = [503]
        await next.pass()
        XCTAssertEqual(next.items.count, 1)
        world.closeAnswers = [404]
        await next.pass()
        XCTAssertTrue(next.items.isEmpty)
        XCTAssertEqual(world.stored, "")
    }

    func testTheRecordIsKeptUntilItIsSaved() async {
        let world = World()
        let q = queue(world)
        q.add(item(world, save: true))
        q.report(code: "ABC234", closeStatus: 200, saved: false)
        XCTAssertEqual(q.items.first?.closed, true)
        world.saves = [false, true]
        await q.pass()
        XCTAssertEqual(q.items.count, 1)
        await q.pass()
        XCTAssertTrue(q.items.isEmpty)
        XCTAssertEqual(world.closes, 0, "closed already")
        XCTAssertEqual(world.saved, 2)
    }

    func testNothingIsTriedAfterADay() async {
        let world = World()
        let q = queue(world)
        q.add(item(world))
        world.now.addTimeInterval(R.maxAge + 1)
        await q.pass()
        XCTAssertTrue(q.items.isEmpty)
        XCTAssertEqual(world.closes, 0)
    }
}
