import XCTest

/// A room remembers what you share, and starts with it after one yes (plans/rooms/briefs/day-26-share-kept.md).
final class RoomShareKeptTests: XCTestCase {
    private let builtIn = RoomShareDisplay(id: "in", name: "Built-in display", isMain: true)
    private let studio = RoomShareDisplay(id: "st", name: "Studio Display")
    private let keynote = RoomWindowChoice(id: "7", app: "Keynote", title: "Review", appID: "k")

    private var screen: RoomKeptShare { RoomKeptShare(what: .screen, display: "in", name: "Built-in display") }
    private var deck: RoomKeptShare { RoomKeptShare(what: .window, appID: "k", app: "Keynote", title: "Review") }

    private var facts: RoomShareFacts { RoomShareFacts(displays: [builtIn, studio], windows: [keynote]) }

    private func changed(_ change: (inout RoomShareFacts) -> Void) -> RoomShareFacts {
        var out = facts
        change(&out)
        return out
    }

    private func ask(_ kept: RoomKeptShare, record: Bool = false, facts: RoomShareFacts? = nil) -> RoomShareAsk {
        RoomShareAsk.opening(kept, record: record, facts: facts ?? self.facts)!
    }

    // MARK: Card or nothing

    func testNothingKeptOrSwitchedOffAsksNothing() {
        XCTAssertNil(RoomShareAsk.opening(nil, record: true, facts: facts))
        var off = screen
        off.on = false
        XCTAssertNil(RoomShareAsk.opening(off, record: true, facts: facts))
    }

    func testSomeoneElseSharingOrAlreadySharingAsksNothing() {
        XCTAssertNil(RoomShareAsk.opening(screen, record: true, facts: changed { $0.someoneElseShares = true }))
        XCTAssertNil(RoomShareAsk.opening(screen, record: true, facts: changed { $0.sharing = true }))
    }

    func testAKeptScreenIsOfferedByName() {
        let card = ask(screen).card(facts)!
        XCTAssertEqual(card.title, RoomShareAsk.question)
        XCTAssertEqual(card.what, "Built-in display")
        XCTAssertEqual(card.subject, .screen("in"))
        XCTAssertEqual(card.main, .share)
        XCTAssertEqual(card.others, [.notNow])
        XCTAssertNil(card.note)
    }

    func testWithRecordingItIsOneQuestion() {
        let card = ask(screen, record: true).card(facts)!
        XCTAssertEqual(card.title, RoomShareAsk.withRecording)
        XCTAssertEqual(card.main, .start)
        XCTAssertEqual(card.others, [.recordWithout, .notNow])
    }

    func testAnUnpluggedScreenOffersTheOneThatIsThere() {
        var kept = screen
        kept.display = "gone"
        kept.name = "LG TV"
        let card = ask(kept).card(facts)!
        XCTAssertEqual(card.what, "Built-in display")
        XCTAssertEqual(card.note, "LG TV isn\u{2019}t plugged in.")
        XCTAssertNil(RoomShareAsk.opening(kept, record: false, facts: changed { $0.displays = [] }))
    }

    func testAWindowThatIsNotOpenOffersTheChooserAndTheWholeScreen() {
        let card = ask(deck, record: true).card(changed { $0.windows = [] })!
        XCTAssertEqual(card.note, "Review is not open.")
        XCTAssertEqual(card.main, .chooseWindow)
        XCTAssertEqual(card.others, [.wholeScreen, .recordWithout, .notNow])
        XCTAssertNil(card.subject)
    }

    func testNoPermissionDrawsNoStillAndTheYesGoesTheUsualWay() {
        let locked = changed { $0.allowed = false; $0.windows = [] }
        XCTAssertNil(ask(screen).card(locked)!.subject)
        var window = ask(deck)
        XCTAssertEqual(window.card(locked)!.what, "Keynote")
        XCTAssertNil(window.card(locked)!.note)
        XCTAssertEqual(window.press(.share, facts: locked), [.chooseWindow])
        XCTAssertEqual(ask(RoomKeptShare(what: .whiteboard)).card(locked)!.subject, .whiteboard)
    }

    func testACameraCardComesFirst() {
        XCTAssertNil(ask(screen).card(changed { $0.trouble = true }))
    }

    // MARK: What the review found (n2-V14)

    func testAWindowIsOfferedOnlyWhenItsTitleMatches() {
        let bank = RoomWindowChoice(id: "9", app: "Keynote", title: "Bank", appID: "k")
        let gone = changed { $0.windows = [bank] }
        let card = ask(deck).card(gone)!
        XCTAssertEqual(card.main, .chooseWindow)
        XCTAssertEqual(card.others, [.wholeScreen, .notNow])
        XCTAssertEqual(card.note, "Review is not open.")
        var a = ask(deck)
        XCTAssertEqual(a.press(.share, facts: gone), [], "the window drawn is not the one there now")
    }

    func testAShareStartedSomeOtherWayNeverStartsTheRecording() {
        var a = ask(screen, record: true)
        let other = changed { $0.sharing = true; $0.live = true }
        XCTAssertEqual(a.follow(other, at: 0), [])
        XCTAssertEqual(a.follow(other, at: 9), [])
        XCTAssertEqual(a.card(other)?.title, "Start recording?")
    }

    func testNoButtonOfTheCardIsPressedByReturnFromSomewhereElse() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for path in ["App/UI/RoomsIslandView.swift", "App/UI/Rooms/Room/RoomShareEscape.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            XCTAssertFalse(source.contains(".defaultAction"), path)
            XCTAssertFalse(source.contains(".keyboardShortcut(.return"), path)
        }
    }

    // MARK: What a yes does

    func testAYesSharesWhatIsShown() {
        var a = ask(screen)
        XCTAssertEqual(a.press(.share, facts: facts), [.screen("in")])
        XCTAssertEqual(a.tried(changed { $0.sharing = true }, at: 0), [])
        XCTAssertTrue(a.isDone)
        var w = ask(deck)
        XCTAssertEqual(w.press(.share, facts: facts), [.window("7")])
        var b = ask(RoomKeptShare(what: .whiteboard))
        XCTAssertEqual(b.press(.share, facts: facts), [.whiteboard])
    }

    func testRecordingWaitsForThePicture() {
        var a = ask(screen, record: true)
        XCTAssertEqual(a.press(.start, facts: facts), [.screen("in")])
        let asked = changed { $0.sharing = true }
        XCTAssertEqual(a.tried(asked, at: 10), [])
        XCTAssertEqual(a.card(asked)?.title, RoomShareAsk.waitingTitle)
        XCTAssertEqual(a.follow(asked, at: 12), [])
        XCTAssertEqual(a.follow(changed { $0.sharing = true; $0.live = true }, at: 13), [.record])
        XCTAssertTrue(a.isDone)
        XCTAssertEqual(a.follow(changed { $0.sharing = true; $0.live = true }, at: 14), [])
    }

    func testNoPictureInFiveSecondsAsksAboutRecordingWithoutIt() {
        var a = ask(screen, record: true)
        _ = a.press(.start, facts: facts)
        let asked = changed { $0.sharing = true }
        _ = a.tried(asked, at: 0)
        XCTAssertEqual(a.follow(asked, at: 4.9), [])
        XCTAssertEqual(a.follow(asked, at: 5), [])
        let card = a.card(asked)!
        XCTAssertEqual(card.title, RoomShareAsk.failedTitle)
        XCTAssertEqual(card.main, .recordWithout)
        XCTAssertEqual(card.others, [.notNow])
        var no = a
        XCTAssertEqual(a.press(.recordWithout, facts: asked), [.stopShare, .record])
        XCTAssertEqual(no.press(.notNow, facts: asked), [.stopShare])
        XCTAssertTrue(a.isDone && no.isDone)
    }

    func testAPictureThatComesLateStillStartsTheRecordingSaidYesTo() {
        var a = ask(screen, record: true)
        _ = a.press(.start, facts: facts)
        _ = a.tried(changed { $0.sharing = true }, at: 0)
        _ = a.follow(changed { $0.sharing = true }, at: 6)
        XCTAssertEqual(a.follow(changed { $0.sharing = true; $0.live = true }, at: 7), [.record])
    }

    func testARefusedShareSaysSoAndNeverRecordsByItself() {
        var a = ask(screen, record: true)
        _ = a.press(.start, facts: facts)
        XCTAssertEqual(a.tried(facts, at: 0), [])
        XCTAssertEqual(a.card(facts)?.title, RoomShareAsk.failedTitle)
        var b = ask(screen)
        _ = b.press(.share, facts: facts)
        _ = b.tried(facts, at: 0)
        XCTAssertTrue(b.isDone)
    }

    func testNotNowSharesAndRecordsNothing() {
        var a = ask(screen, record: true)
        XCTAssertEqual(a.press(.notNow, facts: facts), [])
        XCTAssertTrue(a.isDone)
        XCTAssertNil(a.card(facts))
        XCTAssertEqual(a.press(.start, facts: facts), [])
    }

    func testRecordWithoutSharing() {
        var a = ask(screen, record: true)
        XCTAssertEqual(a.press(.recordWithout, facts: facts), [.record])
    }

    func testAButtonTheCardDoesNotShowDoesNothing() {
        var a = ask(screen)
        for choice in [RoomShareChoice.start, .recordWithout, .chooseWindow, .wholeScreen] {
            XCTAssertEqual(a.press(choice, facts: facts), [])
        }
        XCTAssertFalse(a.isDone)
    }

    func testChoosingAWindowComesBackToTheCardWhenNothingIsPicked() {
        var a = ask(deck)
        let gone = changed { $0.windows = [] }
        XCTAssertEqual(a.press(.chooseWindow, facts: gone), [.chooseWindow])
        XCTAssertNil(a.card(changed { $0.choosing = true }))
        _ = a.follow(changed { $0.choosing = true }, at: 0)
        _ = a.follow(gone, at: 1)
        XCTAssertNotNil(a.card(gone))
        _ = a.press(.chooseWindow, facts: gone)
        _ = a.follow(changed { $0.sharing = true }, at: 2)
        XCTAssertTrue(a.isDone)
    }

    func testSharingByHandAnswersIt() {
        var a = ask(screen)
        XCTAssertEqual(a.follow(changed { $0.sharing = true; $0.live = true }, at: 0), [])
        XCTAssertTrue(a.isDone)
    }

    func testRecordingByHandLeavesOnlyTheShareQuestion() {
        var a = ask(screen, record: true)
        XCTAssertEqual(a.follow(changed { $0.recording = true }, at: 0), [])
        XCTAssertEqual(a.card(facts)?.title, RoomShareAsk.question)
    }

    func testSomeoneElseStartingToShareLeavesOnlyTheRecordingQuestion() {
        var a = ask(screen, record: true)
        let theirs = changed { $0.someoneElseShares = true }
        XCTAssertEqual(a.follow(theirs, at: 0), [])
        XCTAssertEqual(a.card(theirs)?.title, RoomShareAsk.recordTitle)
        XCTAssertEqual(a.press(.start, facts: theirs), [.record])
        XCTAssertTrue(a.isDone)
    }

    func testNotNowToStartRecordingLeavesTheOtherShareAlone() {
        var a = ask(screen, record: true)
        let other = changed { $0.sharing = true; $0.live = true }
        _ = a.follow(other, at: 0)
        XCTAssertEqual(a.card(other)?.others, [.notNow])
        XCTAssertEqual(a.press(.notNow, facts: other), [])
        XCTAssertTrue(a.isDone)
    }

    func testARefusedShareThenASharedByHandAsksAboutRecording() {
        var a = ask(screen, record: true)
        _ = a.press(.start, facts: facts)
        _ = a.tried(facts, at: 0)
        let other = changed { $0.sharing = true; $0.live = true }
        XCTAssertEqual(a.follow(other, at: 1), [])
        XCTAssertEqual(a.card(other)?.title, RoomShareAsk.recordTitle)
    }

    func testAWaitingRecordingIsSaidToNotHaveStarted() {
        let a = ask(screen, record: true)
        XCTAssertEqual(a.card(facts)?.owes, true)
        XCTAssertEqual(a.card(facts)?.pill, "Share your screen? Not recording yet")
        XCTAssertEqual(ask(screen).card(facts)?.pill, "Share your screen?")
        var b = a
        _ = b.follow(changed { $0.sharing = true }, at: 0)
        XCTAssertEqual(b.card(facts)?.pill, "Start recording? Not recording yet")
    }

    func testTwoWindowsWithTheSameTitleAreNotGuessedBetween() {
        let two = changed { $0.windows = [keynote, RoomWindowChoice(id: "8", app: "Keynote", title: "Review", appID: "k")] }
        XCTAssertEqual(ask(deck).card(two)?.main, .chooseWindow)
        XCTAssertEqual(ask(deck).card(two)?.note, "More than one window is called Review.")
    }

    @MainActor func testEscapeIsNotNowOnlyWhenNothingElseIsOpen() throws {
        var m = try XCTUnwrap(SampleRoomStore(state: "room-on-your-own").current)
        m.cardOpen = false
        m.knocks = []
        XCTAssertNil(m.card)
        XCTAssertTrue(m.cardTakesEscape)
        var menu = m
        menu.menuOpen = true
        var panel = m
        panel.cardOpen = true
        var sheet = m
        sheet.sheet = .stopRecording(title: "", text: "")
        for open in [menu, panel, sheet] { XCTAssertFalse(open.cardTakesEscape) }
    }

    @MainActor func testTheFoldedBarHasTheCardBeforeANewScreen() throws {
        var m = try XCTUnwrap(SampleRoomStore(state: "room-remote-people").current)
        m.knocks = []
        m.shareAsk = ask(screen).card(facts)
        XCTAssertTrue(m.asksShare)
    }

    func testTheMenuBarHasARowForAnUnansweredCard() {
        let rows = RoomsStatusRules.rows(recording: .idle, updates: false, share: "Share your screen?")
        XCTAssertEqual(rows.prefix(2).map { RoomsStatusRules.plain($0).title }, ["Open Greenroom", "Share your screen?"])
        XCTAssertFalse(RoomsStatusRules.rows(recording: .idle, updates: false).contains { RoomsStatusRules.plain($0).title.hasPrefix("Share") })
    }

    // MARK: What is kept

    func testTheSwitchIsLeftAsThePersonSetItAndTheFirstShareTurnsItOn() {
        XCTAssertTrue(RoomKeptShare.kept(nil, sharing: screen).on)
        var off = screen
        off.on = false
        let next = RoomKeptShare.kept(off, sharing: deck)
        XCTAssertFalse(next.on)
        XCTAssertEqual(next.what, .window)
        XCTAssertNil(RoomKeptShare.switched(nil, on: false))
        XCTAssertEqual(RoomKeptShare.switched(nil, on: true)?.what, .screen)
        XCTAssertEqual(RoomKeptShare.switched(screen, on: false)?.on, false)
        XCTAssertEqual(RoomKeptShare.line(nil), "Whole screen")
        XCTAssertEqual(RoomKeptShare.line(screen), "Built-in display")
        XCTAssertEqual(RoomKeptShare.line(deck), "Keynote")
    }

    // MARK: Screens the room is using, and a share that stays put (n3-O2)

    func testAShareNeverTakesAScreenTheRoomIsUsing() {
        let tv = RoomShareDisplay(id: "tv", name: "LG TV")
        var f = RoomShareFacts(displays: [builtIn, studio, tv], taken: ["st"])
        XCTAssertEqual(f.screen("tv")?.id, "tv", "the one asked for")
        XCTAssertEqual(f.screen("st")?.id, "in", "in use: the main one first")
        XCTAssertEqual(f.screen("")?.id, "in")
        f.taken = ["st", "in"]
        XCTAssertEqual(f.screen("st")?.id, "tv", "then the next free one")
        f.taken = ["st", "in", "tv"]
        XCTAssertNil(f.screen("st"))
    }

    func testTheCardNamesAFreeScreenAndSaysWhy() {
        var kept = screen
        (kept.display, kept.name) = ("st", "Studio Display")
        let used = changed { $0.taken = ["st"] }
        let card = ask(kept).card(used)!
        XCTAssertEqual(card.what, "Built-in display")
        XCTAssertEqual(card.subject, .screen("in"))
        XCTAssertEqual(card.note, "Studio Display is in use by the room.")
        var a = ask(kept)
        XCTAssertEqual(a.press(.share, facts: used), [.screen("in")])
        // The main screen was remembered by no name, and is now the room\u{2019}s.
        let main = ask(RoomKeptShare()).card(changed { $0.taken = ["in"] })!
        XCTAssertEqual(main.what, "Studio Display")
        XCTAssertEqual(main.note, "Built-in display is in use by the room.")
        XCTAssertNil(ask(RoomKeptShare()).card(facts)!.note)
    }

    func testWithEveryScreenInUseNothingIsSharedAndARecordingCanStillStart() {
        let all = changed { $0.taken = ["in", "st"]; $0.windows = [] }
        let card = ask(screen).card(all)!
        XCTAssertEqual(card.note, RoomShareAsk.noFreeScreen)
        XCTAssertNil(card.main)
        XCTAssertEqual(card.others, [.notNow])
        XCTAssertNil(card.subject)
        var record = ask(screen, record: true)
        XCTAssertEqual(record.card(all)!.main, .recordWithout)
        XCTAssertEqual(record.press(.start, facts: all), [])
        XCTAssertEqual(record.press(.recordWithout, facts: all), [.record])
        XCTAssertEqual(ask(deck).card(all)!.others, [.notNow], "no whole screen to offer")
    }

    /// The saved screen is away, so the share starts on the main one. Made the room\u{2019}s own choice
    /// (`chooseRoomDisplay`), it stays there when the saved one is plugged in.
    func testAShareStaysWhenTheSavedScreenIsPluggedIn() {
        let away = RoomShareFacts(displays: [builtIn])
        let chosen = away.screen("st")!.id
        XCTAssertEqual(chosen, "in")
        let size = CGSize(width: 100, height: 100)
        let both = ["in", "st"].map { DisplayPlan.Display(uuid: $0, pixelSize: size) }
        func decide(_ preferred: String, fellBack: Bool) -> DisplayPlan.Decision {
            DisplayPlan.decide(capture: .init(activeUUID: "in", preferredUUID: preferred, fellBack: fellBack,
                                              activePixelSize: size, isWholeDisplay: true),
                               connected: both, displaySetChanged: true, main: "in")
        }
        XCTAssertEqual(decide(chosen, fellBack: false), .keep)
        XCTAssertNotEqual(decide("st", fellBack: true), .keep, "what it did with the saved choice left alone")
    }

    // MARK: The presses

    @MainActor private final class Hands: RoomShareKeptHands {
        var facts = RoomShareFacts(displays: [RoomShareDisplay(id: "in", name: "Built-in display", isMain: true)])
        var sharedNow: RoomKeptShare?
        var steps: [RoomShareStep] = []
        var listed = false
        var refuses = false
        var redraw: () -> Void = {}

        func shareFacts(windows: Bool) -> RoomShareFacts {
            listed = listed || windows
            return facts
        }

        func shareStep(_ step: RoomShareStep) {
            steps.append(step)
            switch step {
            case .screen(let id): facts.sharing = !refuses; sharedNow = RoomKeptShare(what: .screen, display: id, name: id)
            case .window(let id): facts.sharedWindow = id; facts.sharing = !refuses; sharedNow = RoomKeptShare(what: .window, appID: "k", app: "Keynote", title: "Review")
            case .whiteboard: facts.sharing = !refuses
            case .stopShare: facts.sharing = false; facts.live = false
            case .record: facts.recording = true
            case .chooseWindow: facts.choosing = true
            }
            redraw()
        }
    }

    @MainActor func testThePressesAskOnceAndRecordOnce() {
        let hands = Hands()
        let presses = RoomShareKeptPresses(hands: hands)
        var now = 0.0
        presses.clock = { now }
        XCTAssertTrue(presses.open(screen, record: true))
        XCTAssertFalse(hands.listed, "windows are listed only for a kept window")
        XCTAssertNotNil(presses.follow())
        XCTAssertEqual(hands.steps, [], "nothing is shared before the yes")
        presses.press(.start)
        XCTAssertEqual(presses.follow()?.waiting, true)
        hands.facts.live = true
        now = 2
        XCTAssertNil(presses.follow())
        XCTAssertNil(presses.follow())
        XCTAssertEqual(hands.steps, [.screen("in"), .record])
        presses.press(.start)
        XCTAssertEqual(hands.steps, [.screen("in"), .record])
    }

    /// The share\u{2019}s own press draws the room again before the answer is done with.
    @MainActor func testARedrawInTheMiddleOfAYesRecordsOnce() {
        let hands = Hands()
        hands.facts.live = true
        let presses = RoomShareKeptPresses(hands: hands)
        hands.redraw = { _ = presses.follow(); presses.press(.start) }
        _ = presses.open(screen, record: true)
        presses.press(.start)
        XCTAssertNil(presses.follow())
        XCTAssertEqual(hands.steps, [.screen("in"), .record])
    }

    @MainActor func testClosingTheRoomDropsTheQuestion() {
        let hands = Hands()
        let presses = RoomShareKeptPresses(hands: hands)
        XCTAssertFalse(presses.open(screen, record: false))
        presses.end()
        XCTAssertNil(presses.follow())
        presses.press(.share)
        XCTAssertEqual(hands.steps, [])
    }

    /// Random openings and presses: no share before a yes, one record at most, one question an opening.
    @MainActor func testAWalk() {
        var rng = SplitMix(seed: 7)
        var offers = 0
        for round in 0..<600 {
            let hands = Hands()
            hands.facts = facts
            let presses = RoomShareKeptPresses(hands: hands)
            var now = 0.0
            presses.clock = { now }
            let other = RoomKeptShare(what: .screen, display: studio.id, name: studio.name)
            let kept: RoomKeptShare? = [nil, screen, deck, RoomKeptShare(what: .whiteboard), other][rng.below(5)]
            let record = rng.below(2) == 0
            _ = presses.open(kept, record: record)
            var stopped = false
            var againSteps = 0
            var yes = false, said = false, dismissed = false, finished = false
            for _ in 0..<60 {
                now += Double(rng.below(4))
                let before = hands.steps.count
                var sharedAgain = false
                switch rng.below(13) {
                case 0:
                    let choices: [RoomShareChoice] = [.share, .start, .recordWithout, .notNow, .chooseWindow, .wholeScreen]
                    let choice = choices[rng.below(choices.count)]
                    let card = presses.follow()
                    let shown = card.map { $0.main == choice || $0.others.contains(choice) } ?? false
                    if shown && [.share, .start, .wholeScreen, .chooseWindow].contains(choice) { yes = true }
                    if shown && [.share, .start, .wholeScreen, .chooseWindow, .recordWithout].contains(choice) { said = true }
                    if shown && choice == .notNow { dismissed = true }
                    presses.press(choice)
                case 1: hands.facts.live = hands.facts.sharing
                case 2: hands.facts.sharing = false; hands.facts.live = false
                case 3: hands.facts.windows = rng.below(2) == 0 ? [keynote] : []
                case 4:   // unplug and return: what is shared from it stops by itself
                    hands.facts.displays = rng.below(2) == 0 ? [builtIn] : [builtIn, studio]
                    if hands.sharedNow?.display == studio.id && hands.facts.displays == [builtIn] {
                        hands.facts.sharing = false; hands.facts.live = false
                    }
                case 11:   // you stop it, by any way
                    presses.forget()
                    hands.facts.sharing = false; hands.facts.live = false
                    stopped = true
                case 12:   // the window\u{2019}s name moves on, or a second takes it
                    let twin = RoomWindowChoice(id: "8", app: "Keynote", title: "Review", appID: "k")
                    var moved = keynote
                    moved.title = "Page two"
                    hands.facts.windows = [[keynote], [moved], [keynote, twin], [twin]][rng.below(4)]
                case 9:   // press what "is back" offers, or its close
                    let offered = presses.again(hands.facts.sharing ? hands.sharedNow : nil) != nil
                    if rng.below(3) == 0 {
                        presses.notAgain()
                        XCTAssertNil(presses.again(nil), "round \(round): still offered after Not now")
                    } else {
                        presses.shareAgain()
                        if offered && hands.steps.count > before { (yes, sharedAgain) = (true, true); againSteps += 1 }
                        if !offered { XCTAssertEqual(hands.steps.count, before, "round \(round): shared unoffered") }
                    }
                case 5: hands.refuses.toggle()
                case 6: hands.facts.choosing = false
                case 7: hands.facts.allowed.toggle()
                case 8:   // from the toolbar or the web
                    hands.facts.sharing = true; hands.facts.live = true
                    hands.facts.sharedWindow = "7"
                    hands.sharedNow = [screen, deck, other][rng.below(3)]
                default: break
                }
                let card = presses.follow()
                if hands.facts.sharing { stopped = false }
                if stopped { XCTAssertNil(presses.again(nil), "round \(round): offered after you stopped it") }
                if presses.again(hands.facts.sharing ? hands.sharedNow : nil) != nil {
                    offers += 1
                    XCTAssertFalse(hands.facts.sharing, "round \(round): offered over a share")
                    if let gone = presses.back.gone, gone.what == .screen {
                        XCTAssertTrue(hands.facts.displays.contains { $0.id == gone.display }, "round \(round): not there")
                    }
                }
                let new = hands.steps.dropFirst(before)
                if !yes {
                    XCTAssertFalse(new.contains { if case .screen = $0 { return true }
                        if case .window = $0 { return true }; return $0 == .whiteboard }, "round \(round): shared without a yes")
                }
                if dismissed { XCTAssertNil(card, "round \(round): asked again after Not now"); XCTAssertTrue(sharedAgain || new.allSatisfy { $0 == .stopShare }) }
                if finished { XCTAssertNil(card, "round \(round): a second card") }
                if presses.ask?.isDone == true { finished = true }
                XCTAssertLessThanOrEqual(hands.steps.filter { $0 == .record }.count, 1, "round \(round)")
                if !said { XCTAssertFalse(new.contains(.record), "round \(round): recorded without a press") }
                if kept == nil { XCTAssertNil(card); XCTAssertEqual(hands.steps.count, againSteps) }
                if !record { XCTAssertFalse(hands.steps.contains(.record), "round \(round)") }
            }
        }
        XCTAssertGreaterThan(offers, 0, "the walk never came as far as an offer")
    }

    // MARK: Kept with the room, and the opening

    func testWhatWasSharedIsKeptWithTheRoomAndOldFilesReadAsNothing() throws {
        var setup = RoomSetup()
        var kept = deck
        kept.on = false
        setup.share = kept
        let data = try JSONEncoder().encode(setup)
        XCTAssertEqual(try JSONDecoder().decode(RoomSetup.self, from: data).share, kept)
        XCTAssertNil(try JSONDecoder().decode(RoomSetup.self, from: Data("{}".utf8)).share)
        XCTAssertNil(try JSONDecoder().decode(RoomSetup.self, from: Data(#"{"share":{"what":"new"}}"#.utf8)).share)
    }

    @MainActor func testTheCardHasTheRecordingAsTheRoomComesUp() throws {
        for held in [true, false] {
            let world = try RoomWorld()
            defer { world.remove() }
            let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
            world.visit.library.update(id) { $0.recordOnOpen = true; $0.remotePeople = .nobody }
            XCTAssertTrue(world.visit.open(id))
            XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
            var offered = 0
            world.beat.offersShare = { _ in offered += 1; return held }
            world.engine.up()
            world.beat.run()
            world.beat.run()
            XCTAssertEqual(offered, 1, "asked once an opening")
            XCTAssertEqual(world.engine.asked.filter { $0 == "record" }.count, held ? 0 : 1)
        }
    }

    private struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func below(_ n: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(n))
        }
    }

    func testItIsOfferedNextTimeOnlyWhenYouWereStillSharingAtTheEnd() throws {
        var kept = RoomKeptShare.kept(nil, sharing: screen)
        XCTAssertNotNil(RoomShareAsk.opening(kept, record: false, facts: facts), "ended while sharing")
        kept.atEnd = false
        XCTAssertNil(RoomShareAsk.opening(kept, record: true, facts: facts), "stopped, or never shared, before the end: the room just opens")
        XCTAssertNotNil(RoomShareAsk.opening(RoomKeptShare.kept(kept, sharing: screen), record: false, facts: facts), "shared again")
        XCTAssertNotNil(RoomShareAsk.opening(RoomKeptShare.switched(kept, on: true), record: false, facts: facts), "turned on by hand")
        let old = try JSONDecoder().decode(RoomKeptShare.self, from: Data(#"{"what":"screen","display":"in","name":"D","appID":"","app":"","title":"","on":true}"#.utf8))
        XCTAssertNil(RoomShareAsk.opening(old, record: false, facts: facts), "a room from before the rule: not known, so not asked")
        let saved = try JSONDecoder().decode(RoomKeptShare.self, from: JSONEncoder().encode(RoomKeptShare.kept(nil, sharing: screen)))
        XCTAssertNotNil(RoomShareAsk.opening(saved, record: false, facts: facts), "still sharing at the end, read back from the file")
    }
}
