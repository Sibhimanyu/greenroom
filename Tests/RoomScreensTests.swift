import XCTest

/// What each display shows, kept with the display (day 27, displays by device).
final class RoomScreensTests: XCTestCase {
    private func screen(_ uuid: String, name: String? = nil, serial: UInt32? = nil, x: Double = 0) -> ScreenSeen {
        ScreenSeen(identity: ScreenIdentity(uuid: uuid, name: name ?? uuid, vendor: 1,
                                            serial: serial ?? UInt32(uuid.unicodeScalars.reduce(0) { $0 + Int($1.value) })), x: x)
    }
    private func twin(_ uuid: String, x: Double) -> ScreenSeen { screen(uuid, name: "Dell", serial: 0, x: x) }
    private let laptop = ScreenSeen(identity: ScreenIdentity(uuid: "lap", name: "Built-in", vendor: 9, serial: 9))
    private func world(_ extras: [ScreenSeen], room: String = "lap", mirrored: Bool = false) -> ScreenWorld {
        ScreenWorld(screens: [laptop] + extras, roomScreen: room, mirrored: mirrored)
    }
    private func plug(_ s: inout RoomScreens, _ extras: [ScreenSeen], at: TimeInterval) {
        s.handle(.world(world(extras), at: at))
    }
    private func opened(_ extras: [ScreenSeen], answers: [ScreenAnswer] = [], uses: RoomScreenUses? = nil) -> RoomScreens {
        var s = RoomScreens()
        s.handle(.open(answers, uses: uses))
        plug(&s, extras, at: 0)
        return s
    }
    private let mine = DisplayShow.mine([.chat], own: nil)
    private let audience = DisplayShow.audience(layout: "room")

    func testClosedWithXItIsAskedAgainOnlyOncePluggedInAgain() {
        var s = opened([screen("a")])
        s.handle(.later)
        XCTAssertNil(s.ask)
        plug(&s, [screen("a")], at: 500)
        XCTAssertNil(s.ask, "it stays as it is")
        XCTAssertNil(s.on)
        plug(&s, [], at: 501)
        plug(&s, [screen("a")], at: 600)
        XCTAssertEqual(s.ask?.id, "a")
    }

    func testANewDisplayIsAskedAboutAndNothingIsPutOnIt() {
        let s = opened([screen("a")], uses: RoomScreenUses(audience: true, second: true))
        XCTAssertEqual(s.ask, DisplayAsk(id: "a", name: "a", last: nil))
        XCTAssertNil(s.on)
        XCTAssertNil(s.peopleOn)
    }

    func testAKnownDisplayIsConfirmedAndNothingIsPutUpBeforeThePress() {
        var first = opened([screen("a")])
        first.handle(.show("a", mine))
        var s = opened([screen("a")], answers: first.answers, uses: first.uses)
        XCTAssertEqual(s.ask?.last, mine)
        XCTAssertNil(s.peopleOn)
        s.handle(.show("a", mine))
        XCTAssertEqual(s.mine, [RoomMineDisplay(id: "a", pieces: [.chat], own: nil)])
        XCTAssertNil(s.question)
    }

    /// Private content never reaches a display without a press, whatever comes and goes.
    func testNothingPrivateEverGoesUpByItself() {
        var seed: UInt64 = 20_261_227
        func roll(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(n))
        }
        let pool = [screen("a"), screen("b"), twin("c", x: 1), twin("d", x: 2)]
        for run in 0..<600 {
            var s = RoomScreens()
            s.handle(.open([], uses: RoomScreenUses(audience: true, second: true)))
            /// What was last pressed onto each display since it was last gone for good.
            var pressed: [String: ScreenUse] = [:]
            var left: [String: TimeInterval] = [:]
            var clock = 0.0
            for step in 0..<120 {
                clock += Double(roll(25))
                let id = pool[roll(4)].id
                let before = Set(s.screens.map(\.id))
                let event: RoomScreens.Event
                switch roll(12) {
                case 0, 1, 2: event = .world(world(pool.filter { _ in roll(2) == 0 }, mirrored: roll(8) == 0), at: clock)
                case 3: event = .show(id, roll(2) == 0 ? audience : mine)
                case 4: event = roll(2) == 0 ? .show(id, .nothing) : .notNow(id)
                case 5: event = roll(2) == 0 ? .later : .askAgain
                case 6: event = .turnOff(roll(2) == 0 ? .audience : .people)
                case 7: event = roll(2) == 0 ? .sleep : .wake
                case 8: event = .forget(id)
                case 9: event = .open(s.answers, uses: s.uses)
                case 10: event = .uses(RoomScreenUses(audience: roll(2) == 0, second: roll(2) == 0))
                default: event = .layout(roll(2) == 0 ? "room" : "auto")
                }
                var at: TimeInterval?
                if case .world(_, let time) = event, !s.asleep { at = time }
                if case .show(let id, let show) = event, before.contains(id) { pressed[id] = show.use }
                if case .open = event { pressed = [:]; left = [:] }
                s.handle(event)
                if let at {
                    let now = Set(s.screens.map(\.id))
                    for (id, time) in left where at - time > RoomScreens.flicker { pressed[id] = nil; left[id] = nil }
                    for id in before.subtracting(now) { left[id] = at }
                    for id in now { left[id] = nil }
                }
                let where_ = "run \(run) step \(step) \(event)"
                for shown in s.mine { XCTAssertEqual(pressed[shown.id], .people, "private unpressed: " + where_) }
                XCTAssertTrue(Set(s.audienceOn).isDisjoint(with: s.mine.map(\.id)), where_)
                if let question = s.question {
                    XCTAssertTrue(s.screens.contains { $0.id == question }, where_)
                    XCTAssertNil(s.shown[question], where_)
                }
                if testRun?.failureCount ?? 0 > 0 { return }
            }
        }
    }

    func testBackWithinAMinuteIsAsItWas() {
        var s = opened([screen("a"), screen("b")])
        s.handle(.show("a", audience))
        s.handle(.show("b", mine))
        plug(&s, [], at: 10)
        XCTAssertNil(s.on)
        plug(&s, [screen("a"), screen("b")], at: 69)
        XCTAssertEqual([s.on, s.peopleOn], ["a", "b"])
        XCTAssertNil(s.question)
        XCTAssertFalse(s.hasNewScreen)
    }

    func testBackAfterAMinuteIsConfirmedAgain() {
        var s = opened([screen("a")])
        s.handle(.show("a", mine))
        plug(&s, [], at: 10)
        plug(&s, [screen("a")], at: 75)
        XCTAssertNil(s.peopleOn)
        XCTAssertEqual(s.ask?.last, mine)
    }

    func testNotNowStaysThroughAFlickerAndEndsWithTheVisit() {
        var s = opened([screen("a")])
        s.handle(.show("a", mine))
        s.handle(.open(s.answers, uses: s.uses))
        plug(&s, [screen("a")], at: 0)
        s.handle(.notNow("a"))
        plug(&s, [], at: 1)
        plug(&s, [screen("a")], at: 5)
        XCTAssertNil(s.question)
        XCTAssertFalse(s.hasNewScreen)
        XCTAssertEqual(s.answers.map(\.show), [mine], "what is remembered stays")
        XCTAssertEqual(opened([screen("a")], answers: s.answers, uses: s.uses).ask?.last, mine)
    }

    func testLeaveItAsItIsIsNeverAskedAgain() {
        var s = opened([screen("a")])
        s.handle(.show("a", .nothing))
        XCTAssertNil(s.question)
        let next = opened([screen("a")], answers: s.answers)
        XCTAssertNil(next.question)
        XCTAssertFalse(next.hasNewScreen)
        XCTAssertEqual(next.known, [DisplayKnown(id: "a", name: "a", show: .nothing, isHere: true)])
    }

    func testAskMeLaterKeepsThePill() {
        var s = opened([screen("a")])
        s.handle(.later)
        XCTAssertNil(s.question)
        XCTAssertTrue(s.hasNewScreen)
        s.handle(.askAgain)
        XCTAssertEqual(s.question, "a")
    }

    func testSeveralDisplaysAreAskedOneAfterAnotherAndCounted() {
        var s = opened([screen("a"), screen("b"), screen("c")])
        XCTAssertEqual([s.ask?.id, s.ask?.at.map(String.init), s.ask?.of.map(String.init)], ["a", "1", "3"])
        s.handle(.show("a", mine))
        XCTAssertEqual([s.ask?.at, s.ask?.of], [2, 3])
        XCTAssertEqual(s.ask?.id, "b")
        s.handle(.later)
        XCTAssertEqual(s.ask?.id, "c")
        s.handle(.show("c", .nothing))
        XCTAssertNil(s.ask)
        XCTAssertTrue(s.hasNewScreen)
        var one = opened([screen("a")])
        XCTAssertNil(one.ask?.at)
        one.handle(.show("a", mine))
        plug(&one, [screen("a"), screen("b")], at: 5)
        XCTAssertNil(one.ask?.of, "a new round")
    }

    func testAnyNumberOfPrivateDisplaysEachWithItsOwn() {
        var s = opened([screen("a"), screen("b"), screen("c")])
        s.handle(.show("a", .mine([.chat], own: nil)))
        s.handle(.show("b", .mine([.everyone], own: "x")))
        s.handle(.show("c", .mine([], own: nil)))
        XCTAssertEqual(s.mine, [RoomMineDisplay(id: "a", pieces: [.chat], own: nil),
                                RoomMineDisplay(id: "b", pieces: [.everyone], own: "x"),
                                RoomMineDisplay(id: "c", pieces: [], own: nil)])
    }

    func testASecondAudienceDisplayShowsTheSamePicture() {
        var s = opened([screen("a"), screen("b")])
        s.handle(.show("a", .audience(layout: "room")))
        s.handle(.show("b", .audience(layout: "auto")))
        XCTAssertEqual(s.audienceOn, ["a", "b"])
        XCTAssertEqual(s.layout, "auto")
        XCTAssertEqual(s.shown["a"], .audience(layout: "auto"))
        XCTAssertEqual(Set(s.answers.map(\.show)), [.audience(layout: "auto")], "never two audience layouts")
        s.handle(.layout("recording"))
        XCTAssertEqual(Set(s.shown.values), [.audience(layout: "recording")])
        // Its confirmation offers the picture that is up, not the one it last had.
        plug(&s, [screen("a")], at: 10)
        s.handle(.layout("room"))
        plug(&s, [screen("a"), screen("b")], at: 100)
        XCTAssertEqual(s.ask?.last, .audience(layout: "room"))
        XCTAssertEqual(s.on, "a")
    }

    func testTheSecondOfTwoSaysWhatTheFirstWasGivenAndHasItsNumberOnIt() {
        var s = opened([screen("a"), screen("b")])
        XCTAssertEqual(s.numbers, ["a": 1, "b": 2])
        XCTAssertEqual(s.ask.map(RoomDisplaysRules.question), "What is display 1?")
        s.handle(.show("a", audience))
        XCTAssertEqual(s.ask?.id, "b")
        XCTAssertEqual(s.ask.map(RoomDisplaysRules.question), "What is display 2?")
        XCTAssertEqual(s.ask?.round.map { RoomDisplaysRules.turn($0, asked: "b", in: []) }, ["Audience screen", "Choose below"])
        XCTAssertEqual(s.numbers, ["b": 2], "never a number over what the audience sees")
        s.handle(.show("b", mine))
        XCTAssertNil(s.ask)
        XCTAssertTrue(s.numbers.isEmpty)
    }

    func testTwoAlikeWithNoSerialAreNeverGuessed() {
        var one = opened([twin("l", x: -100)])
        one.handle(.show("l", mine))
        let both = opened([twin("l", x: -100), twin("r", x: 100)], answers: one.answers)
        XCTAssertNil(both.ask?.last, "which one it was cannot be told: asked, not confirmed")
        XCTAssertEqual(both.numbers, ["l": 1, "r": 2])
        XCTAssertEqual(both.label("l"), "Dell, the left one")
        var s = opened([twin("l", x: -100), twin("r", x: 100)])
        s.handle(.show("l", audience))
        s.handle(.show("r", mine))
        // Both out and back: they may have changed places, so nothing private goes back by itself.
        plug(&s, [], at: 10)
        plug(&s, [twin("l", x: -100), twin("r", x: 100)], at: 20)
        XCTAssertNil(s.peopleOn)
        XCTAssertEqual(s.question, "r")
        XCTAssertNil(s.ask?.last)
        // One alone that flickers is the same one.
        var t = opened([twin("l", x: -100), twin("r", x: 100)])
        t.handle(.show("r", mine))
        plug(&t, [twin("l", x: -100)], at: 10)
        plug(&t, [twin("l", x: -100), twin("r", x: 100)], at: 20)
        XCTAssertEqual(t.peopleOn, "r")
        // Met apart with different things: a lone one is asked about.
        var apart = opened([twin("l", x: 0)])
        apart.handle(.show("l", mine))
        plug(&apart, [], at: 100)
        plug(&apart, [twin("r", x: 0)], at: 200)
        apart.handle(.show("r", audience))
        XCTAssertNil(opened([twin("l", x: 0)], answers: apart.answers).ask?.last)
    }

    func testADisplayIsKnownOnAnotherPortAndAnotherOneOnTheSamePortIsNew() {
        var s = opened([screen("a", name: "Epson", serial: 42)])
        s.handle(.show("a", audience))
        XCTAssertEqual(opened([screen("z", name: "Epson", serial: 42)], answers: s.answers).ask?.last, audience)
        XCTAssertNil(opened([screen("a", name: "Other", serial: 7)], answers: s.answers).ask?.last)
    }

    func testARememberedDisplayCanBeChangedAndForgottenWhileAway() {
        var s = opened([screen("a"), screen("b")])
        s.handle(.show("a", mine))
        s.handle(.show("b", audience))
        plug(&s, [screen("b")], at: 10)
        XCTAssertEqual(s.known, [DisplayKnown(id: "b", name: "b", show: audience, isHere: true),
                                 DisplayKnown(id: "a", name: "a", show: mine, role: "mine")])
        s.handle(.show("a", .mine([.everyone], own: nil)))
        plug(&s, [screen("a"), screen("b")], at: 20)
        XCTAssertNil(s.peopleOn, "changed while away: asked, not put up")
        XCTAssertEqual(s.ask?.last, .mine([.everyone], own: nil))
        plug(&s, [screen("b")], at: 30)
        s.handle(.forget("a"))
        XCTAssertEqual(s.known.map(\.id), ["b"])
        XCTAssertEqual(s.uses?.second, false)
    }

    func testTheWebReadsWhatTheDisplaysAreFor() {
        var s = opened([screen("a"), screen("b")])
        XCTAssertNil(s.uses)
        s.handle(.show("a", audience))
        s.handle(.show("b", .mine([.recording], own: nil)))
        XCTAssertEqual(s.uses, RoomScreenUses(audience: true, second: true, pieces: [.recording]))
        s.handle(.show("a", .nothing))
        XCTAssertEqual(s.uses?.audience, false)
    }

    func testRoomSettingsSwitchingAUseOffTakesItDownAndOnPutsNothingUp() {
        var s = opened([screen("a"), screen("b")])
        s.handle(.show("a", audience))
        s.handle(.show("b", mine))
        s.handle(.uses(RoomScreenUses(audience: false, second: true, pieces: [.chat])))
        XCTAssertNil(s.on)
        XCTAssertEqual(s.peopleOn, "b")
        s.handle(.uses(RoomScreenUses(audience: true, second: true, pieces: [.everyone])))
        XCTAssertNil(s.on)
        XCTAssertEqual(s.mine.first?.pieces, [.everyone], "the room\u{2019}s pieces changed: the display follows")
    }

    func testSwapExchangesWhatIsUp() {
        var s = opened([screen("a"), screen("b")])
        s.handle(.show("a", audience))
        s.handle(.show("b", mine))
        s.handle(.swap)
        XCTAssertEqual([s.on, s.peopleOn], ["b", "a"])
        XCTAssertEqual(s.answers.first { $0.identity.uuid == "a" }?.show, mine)
    }

    func testSleepAndReopeningAsACallChangeNothing() {
        var s = opened([screen("a")])
        s.handle(.show("a", audience))
        s.handle(.sleep)
        s.handle(.world(world([]), at: 20))
        s.handle(.wake)
        plug(&s, [screen("a")], at: 4000)
        s.handle(.reopenAsCall)
        XCTAssertEqual(s.on, "a")
        XCTAssertNil(s.question)
    }

    func testTheRoomsOwnDisplayIsNeverCovered() {
        var s = opened([screen("big")])
        s.handle(.show("big", audience))
        s.handle(.world(world([screen("big")], room: "big"), at: 10))
        XCTAssertNil(s.on)
        XCTAssertEqual(s.question, "lap")
    }

    // MARK: rooms.json from before

    func testAnOldRoomOpensWithoutLoss() throws {
        let old = """
        {"uses":{"audience":true,"second":true,"pieces":["chat","recording"]},"audience":{"wanted":["room"],"pick":"auto"},
         "mineLayout":"m1","screens":[
          {"identity":{"uuid":"a","name":"Epson","vendor":1,"model":2,"serial":3},"use":"audience"},
          {"identity":{"uuid":"b","name":"LG","vendor":1,"model":2,"serial":4},"use":"people","pieces":["chat","recording"]},
          {"identity":{"uuid":"c","name":"Old","vendor":1,"model":2,"serial":5},"use":"people","pieces":["everyone"]},
          {"identity":{"uuid":"d","name":"Desk","vendor":1,"model":2,"serial":6},"use":"people"},
          {"identity":{"uuid":"e","name":"Off","vendor":1,"model":2,"serial":7},"use":"nothing",
           "offered":["audience","people","nothing"]},
          {"identity":{"uuid":"f","name":"Before","vendor":1,"model":2,"serial":8},"use":"nothing","offered":["nothing"]}]}
        """
        let setup = try JSONDecoder().decode(RoomSetup.self, from: Data(old.utf8))
        XCTAssertEqual(setup.screens.map(\.identity.uuid), ["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(setup.screens.map(\.show), [
            .audience(layout: setup.audience.layout.word), .mine([.chat, .recording], own: "m1"),
            .mine([.everyone], own: nil), .mine([.chat, .recording], own: "m1"), .nothing, .nothing,
        ])
        XCTAssertEqual(setup.uses, RoomScreenUses(audience: true, second: true, pieces: [.chat, .recording]))
        XCTAssertEqual(setup.displaysKnown.map(\.name), ["Epson", "LG", "Old", "Desk", "Off"], "an old Not now is asked again")
        // Kept and read again, the same; and what an earlier build reads is still written.
        let data = try JSONEncoder().encode(setup)
        XCTAssertEqual(try JSONDecoder().decode(RoomSetup.self, from: data).screens, setup.screens)
        let kept = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let screens = try XCTUnwrap(kept["screens"] as? [[String: Any]])
        XCTAssertEqual(screens.map { $0["use"] as? String }, ["audience", "people", "people", "people", "nothing", "nothing"])
        XCTAssertEqual(screens[1]["pieces"] as? [String], ["chat", "recording"])
    }

    func testRoomSettingsOverTheListChangeWhatIsRemembered() {
        var setup = RoomSetup()
        setup.screens = [ScreenAnswer(identity: screen("a").identity, show: .audience(layout: "room")),
                         ScreenAnswer(identity: screen("b").identity, show: .audience(layout: "room"))]
        setup.uses = RoomScreenUses(audience: true)
        setup.set(display: "a", .audience(layout: "auto"))
        XCTAssertEqual(setup.audience.layout, .auto)
        XCTAssertEqual(Set(setup.screens.map(\.show)), [.audience(layout: "auto")])
        setup.set(display: "a", mine)
        XCTAssertEqual(setup.uses?.second, true)
        setup.set(display: "a", nil)
        XCTAssertEqual(setup.screens.map(\.identity.uuid), ["b"])
        XCTAssertEqual(setup.uses?.second, false)
        setup.set(display: "gone", mine)
        XCTAssertEqual(setup.screens.count, 1, "no such display")
    }

    private func seen(_ id: String) -> ScreenSeen { ScreenSeen(identity: ScreenIdentity(uuid: id, name: id)) }

    func testTheRoomsScreenWithNoWindow() {
        func room(_ window: String?, _ bar: String?, _ last: String?, _ builtIn: String?) -> String {
            RoomScreenFeed.roomScreen(window: window, bar: bar, last: last, builtIn: builtIn, present: ["proj", "lap"])
        }
        XCTAssertEqual(room("proj", "lap", nil, nil), "proj")
        XCTAssertEqual(room(nil, "lap", "proj", nil), "lap")
        XCTAssertEqual(room(nil, nil, "lap", "proj"), "lap")
        XCTAssertEqual(room(nil, nil, "gone", "lap"), "lap", "never the first, which may be the projector")
        XCTAssertEqual(room(nil, nil, nil, nil), "proj")
    }

    func testAMissedWake() {
        XCTAssertTrue(RoomScreenFeed.missedWake(asleep: true, mainDisplayAsleep: false))
        XCTAssertFalse(RoomScreenFeed.missedWake(asleep: true, mainDisplayAsleep: true))
        XCTAssertFalse(RoomScreenFeed.missedWake(asleep: false, mainDisplayAsleep: false))
    }

    func testAMirrorSetOfItsOwnIsOneScreenLikeAnyOther() {
        func m(_ id: String, _ main: String, laptop: Bool = false) -> ScreenMirror {
            ScreenMirror(id: id, main: main, builtIn: laptop)
        }
        let pair = [m("a", "a"), m("b", "a")]
        var out = RoomScreenFeed.freeMirrors(pair, roomScreen: "lap")
        XCTAssertEqual(out.free, ["a", "b"])
        XCTAssertEqual(out.unlisted, ["b"])
        // With the room\u{2019}s screen in it, or the laptop\u{2019}s own, it is left out as before.
        out = RoomScreenFeed.freeMirrors(pair, roomScreen: "a")
        XCTAssertEqual(out.free, [])
        XCTAssertEqual(out.unlisted, [])
        out = RoomScreenFeed.freeMirrors([m("a", "a"), m("lap", "a", laptop: true)], roomScreen: "c")
        XCTAssertEqual(out.free, [])
        // Two sets: only the laptop\u{2019}s is left out.
        out = RoomScreenFeed.freeMirrors(pair + [m("lap", "lap", laptop: true), m("c", "lap")], roomScreen: "lap")
        XCTAssertEqual(out.free, ["a", "b"])
    }

    func testTheLidIsSaidOnlyWhenItIsWhatTookTheScreen() {
        func shut(_ was: String?, _ on: String?, _ present: [String], _ builtIn: String?, _ had: Bool = true) -> Bool {
            RoomScreenFeed.lidShut(was: was, on: on, present: present, builtIn: builtIn, hadLaptop: had)
        }
        XCTAssertTrue(shut("a", nil, ["a"], nil))
        XCTAssertFalse(shut("a", nil, ["b"], nil), "unplugged, not shut")
        XCTAssertFalse(shut("a", "a", ["a"], nil))
        XCTAssertFalse(shut("a", nil, ["a", "lap"], "lap"))
        XCTAssertFalse(shut("a", nil, ["a"], nil, false), "a Mac with no screen of its own")
        XCTAssertFalse(shut(nil, nil, ["a"], nil))
    }

    func testOnlyTheMirroredScreensAreLeftOutAndNeverTheLaptop() {
        let all = [seen("lap"), seen("a"), seen("b")]
        let partly = RoomScreenFeed.world(all, roomScreen: "lap", builtIn: "lap", mirrored: ["a"])
        XCTAssertEqual(partly.screens.map(\.id), ["lap", "b"])
        XCTAssertFalse(partly.mirrored)
        XCTAssertTrue(partly.someMirrored)
        XCTAssertTrue(RoomScreenFeed.world(all, roomScreen: "lap", builtIn: "lap", mirrored: ["a", "b"]).mirrored)
        // The room on a big screen: the laptop is not offered.
        XCTAssertEqual(RoomScreenFeed.world(all, roomScreen: "a", builtIn: "lap", mirrored: []).screens.map(\.id), ["a", "b"])
        var s = RoomScreens()
        s.handle(.open([]))
        s.handle(.world(partly, at: 0))
        XCTAssertEqual(s.question, "b")
        XCTAssertTrue(s.saysMirrored)
        s.handle(.show("b", .audience(layout: "room")))
        XCTAssertEqual(s.on, "b")
    }

    func testAWindowInTheWrongPlaceIsPutBack() {
        XCTAssertTrue(RoomScreenFeed.misplaced(wanted: "a", open: false, on: nil, fullScreen: false, goes: 9))
        XCTAssertTrue(RoomScreenFeed.misplaced(wanted: "a", open: true, on: "lap", fullScreen: true, goes: 9))
        XCTAssertTrue(RoomScreenFeed.misplaced(wanted: "a", open: true, on: "a", fullScreen: false, goes: 0))
        XCTAssertFalse(RoomScreenFeed.misplaced(wanted: "a", open: true, on: "a", fullScreen: false, goes: 3))
        XCTAssertFalse(RoomScreenFeed.misplaced(wanted: "a", open: true, on: "a", fullScreen: true, goes: 0))
    }

    @MainActor
    /// Every page with every card open: the question is on the page or in the bar.
    func testTheQuestionIsSeenWhereverYouAre() {
        let ask = DisplayAsk(id: "a", name: "LG TV")
        let cards: [(inout RoomModel) -> Void] = [
            { _ in }, { $0.cardOpen = true }, { $0.recordingsOpen = true }, { $0.add = RoomAddState(panel: .participant) },
            { $0.sheet = .close }, { $0.knocks = [RoomKnock(id: "k", name: "Sam", detail: "")] },
        ]
        for page in RoomsPage.allCases {
            for card in cards {
                var model = SampleRoomStore(state: "room-remote-people").current!
                model.knocks = []
                var audience = RoomAudience()
                audience.ask = ask
                model.audience = audience
                card(&model)
                if !RoomScreenFeed.pageAsks(page.rawValue) {
                    // Someone at the door comes first (`RoomAskingRules`).
                    XCTAssertEqual(RoomBarCard.current(model, seenQuestions: []), model.knocks.first.map(RoomBarCard.door) ?? .screen(ask))
                } else {
                    XCTAssertNotNil(model.audience?.ask)
                }
            }
        }
    }

    func testRoomSettingsWordsAndPresses() {
        var setup = RoomSetup()
        XCTAssertEqual(RoomSetupRules.audienceLine(setup), RoomSetupRules.asks)
        RoomSetupRules.use(.audience, true, &setup)
        XCTAssertEqual(RoomSetupRules.audienceLine(setup), "Same as the room")
        XCTAssertEqual(RoomSetupRules.secondLine(setup), RoomSetupRules.off)
        RoomSetupRules.use(.people, true, &setup)
        XCTAssertEqual(RoomSetupRules.secondLine(setup), "Gallery and chat")
        RoomSetupRules.press(SecondPiece.recording, &setup)
        XCTAssertEqual(RoomSetupRules.secondLine(setup), "Gallery, recording and chat")
        RoomSetupRules.press(RoomAudiencePart.recording, &setup)
        XCTAssertEqual(setup.audience.wanted, [.recording], "the recording is a whole picture")
        RoomSetupRules.press(RoomAudiencePart.sharedScreen, &setup)
        XCTAssertEqual(setup.audience.wanted, [.sharedScreen])
        XCTAssertFalse(RoomSetupRules.parts(setup).contains(.recording))
        XCTAssertEqual(RoomSetupRules.recordingLine(setup), "Same as my view")
        setup.separateRecording = true
        setup.recordingLayout = .activeSpeaker
        XCTAssertEqual(RoomSetupRules.recordingLine(setup), "Separate: Active speaker")
        XCTAssertTrue(RoomSetupRules.parts(setup).contains(.recording))
        XCTAssertFalse(RoomSetupRules.canSwap(setup))
    }
}

final class RoomMinePresetTests: XCTestCase {
    func testEveryPresetComesBackFromItsPiecesAfterSaving() throws {
        for preset in RoomMinePreset.allCases {
            let kept = try JSONDecoder().decode([SecondPiece].self, from: JSONEncoder().encode(preset.pieces))
            XCTAssertEqual(RoomMinePreset.matching(kept), preset)
            XCTAssertEqual(RoomMinePreset.matching(kept.reversed()), preset)
        }
    }

    func testOldTicksReadAsThePresetOrAsYourOwn() {
        XCTAssertEqual(RoomMinePreset.matching(SecondPiece.first), .galleryChat)
        XCTAssertEqual(RoomMinePreset.matching([.recording]), nil)
        XCTAssertEqual(RoomMinePreset.matching([]), nil)
    }

    func testChatAndQuestionsIsOfferedOnlyWithQuestionsOnOrChosen() {
        XCTAssertFalse(RoomMinePreset.offered(questions: false, pieces: SecondPiece.first).contains(.chatQuestions))
        XCTAssertTrue(RoomMinePreset.offered(questions: true, pieces: []).contains(.chatQuestions))
        XCTAssertTrue(RoomMinePreset.offered(questions: false, pieces: [.questions, .chat]).contains(.chatQuestions))
    }

    func testTheSpeakerSitsWhereEveryoneWould() {
        let size = CGSize(width: 1920, height: 1080)
        let gallery = SecondDisplayLayout.arrange([.everyone, .chat], in: size).places
        let speaker = SecondDisplayLayout.arrange([.speaker, .chat], in: size).places
        XCTAssertEqual(speaker[.speaker], gallery[.everyone])
        XCTAssertEqual(speaker[.chat], gallery[.chat])
        XCTAssertNil(speaker[.everyone])
    }
}

final class RoomMineLayoutTests: XCTestCase {
    private func setup(_ pieces: [SecondPiece] = SecondPiece.first) -> RoomSetup {
        var out = RoomSetup()
        out.uses = RoomScreenUses(second: true, pieces: pieces)
        return out
    }

    func testMakingYourOwnStartsAsWhatIsOnIt() {
        let made = RoomMineLayouts.request(nil, room: UUID(), setup: setup([.recording, .chat]))
        XCTAssertTrue(made.isNew)
        XCTAssertTrue(made.forMine)
        XCTAssertEqual(RoomMineLayouts.pieces(made.layout), [.recording, .chat])
        XCTAssertTrue(made.layout.canSave)
    }

    func testItsNameSaysRecordingAndNeverScreen() {
        let made = RoomMineLayouts.request(nil, room: UUID(), setup: setup([.recording, .chat]))
        XCTAssertEqual(made.layout.name, "Recording + chat")
        var editing = RoomLayoutEditing(made.layout, mine: true)
        editing.add(.question)
        XCTAssertFalse(editing.draft.name.contains("Screen"), editing.draft.name)
    }

    func testAKeptOneIsChosenWhileItsPiecesAreTheRoomsPieces() throws {
        var s = setup()
        let layout = RoomMineLayouts.request(nil, room: UUID(), setup: s).layout
        s.ownLayouts = [layout]
        s.mineLayout = layout.id
        XCTAssertEqual(RoomMineLayouts.chosen(s)?.id, layout.id)
        let kept = try JSONDecoder().decode(RoomSetup.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(RoomMineLayouts.chosen(kept)?.id, layout.id)

        s.uses?.pieces = [.everyone]
        XCTAssertNil(RoomMineLayouts.chosen(s), "chosen another way since")
        s = kept
        s.ownLayouts = []
        XCTAssertNil(RoomMineLayouts.chosen(s), "deleted")
    }

    func testARoomFromBeforeHasNoneAndWritesNone() throws {
        let data = try JSONEncoder().encode(RoomSetup())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("mineLayout"))
        XCTAssertNil(try JSONDecoder().decode(RoomSetup.self, from: data).mineLayout)
    }

    func testPartsThatMyDisplayCannotShowAreLeftOut() {
        let layout = RoomOwnLayout(name: "x", parts: [
            RoomLayoutPart(role: .me, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 1)),
            RoomLayoutPart(role: .chat, rect: UnitRect(x: 0.5, y: 0, w: 0.5, h: 1))])
        XCTAssertEqual(RoomMineLayouts.pieces(layout), [.chat])
        let size = CGSize(width: 1600, height: 900)
        let places = RoomMineLayouts.places(layout, in: size)
        XCTAssertEqual(Array(places.keys), [.chat])
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(places[.chat]!))
    }
}
