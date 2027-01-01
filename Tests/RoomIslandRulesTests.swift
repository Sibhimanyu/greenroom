import XCTest

/// What happens by itself in a room is said on the island, and nowhere else (day 31).
final class RoomIslandRulesTests: XCTestCase {
    private let office = SavedRoom(name: "Office")

    private func model(_ change: (inout RoomModel) -> Void = { _ in }) -> RoomModel {
        var m = RoomModel(room: office)
        change(&m)
        return m
    }

    private let maya = RoomKnock(id: "maya", name: "Maya Raman", detail: "From your invite link")
    private let urgent = RoomProblem(kind: .stillHeard, text: "Participants may still hear you.", button: "OK")

    // MARK: What waits, and in what order

    func testTheMostImportantCardFirstAndAnUrgentOneBeforeAll() {
        var m = model {
            $0.knocks = [maya]
            $0.laptopAsking = "Ravi"
            $0.slideShowOffer = true
        }
        XCTAssertEqual(RoomIslandRules.standing(m).map(\.key), ["door|maya", "laptop|Ravi", "slideShow"])
        m.problem = urgent
        XCTAssertEqual(RoomIslandRules.standing(m).first?.title, urgent.text)
        XCTAssertEqual(RoomIslandRules.standing(m).first?.urgent, true)
    }

    func testTheDoorIsAskedByNameWithItsTwoAnswers() {
        let card = RoomIslandRules.door([maya])
        XCTAssertEqual(card?.title, "Maya Raman is here")
        XCTAssertEqual(card?.buttons.map(\.label), ["Let in", "Not now"])
        XCTAssertEqual(card?.buttons.map(\.press), [.letIn("maya"), .notNow("maya")])
        XCTAssertNil(card?.seconds, "it stays until it is answered")
        XCTAssertNil(RoomIslandRules.door([]))
    }

    func testEveryNameIsSeenBeforeOnePressLetsThemAllIn() {
        func knocks(_ count: Int) -> [RoomKnock] { (1...count).map { RoomKnock(id: "\($0)", name: "P\($0)", detail: "") } }
        let few = RoomIslandRules.door(knocks(2))
        XCTAssertEqual(few?.buttons.map(\.press), [.letAll(["1", "2"]), .seeDoor])
        let many = RoomIslandRules.door(knocks(9))
        XCTAssertEqual(many?.buttons.map(\.press), [.seeDoor])
    }

    // MARK: News

    func testANewsMessagePassesAndOneWithAButtonStaysLonger() {
        let ok = RoomIslandRules.news(model { $0.toast = RoomToast(text: "Link copied", button: "OK") })
        XCTAssertEqual(ok.first?.seconds, 3)
        XCTAssertEqual(ok.first?.buttons.count, 0, "no OK button")
        XCTAssertEqual(ok.first?.after, .toast)
        XCTAssertEqual(ok.first?.close, .run(.toast), "the x does what OK did")
        var clip = RoomToast(text: RoomClipRules.kept(seconds: 60), button: RoomClipRules.showButton, passes: true)
        clip.still = true
        let card = RoomIslandRules.news(model { $0.toast = clip }).first
        XCTAssertEqual(card?.title, "Saved the last minute")
        XCTAssertEqual(card?.buttons.map(\.label), ["Show"])
        XCTAssertEqual(card?.still, .recorded)
    }

    func testWhatHappensByItselfIsSaidOnce() {
        let before = model()
        let recording = model { $0.recording = RoomTake(seconds: 0) }
        XCTAssertEqual(RoomIslandRules.events(from: before, to: recording, counted: false).map(\.title), ["Recording"])
        XCTAssertEqual(RoomIslandRules.events(from: before, to: recording, counted: true), [], "the count down said it")
        var paused = recording
        paused.recording?.paused = true
        XCTAssertEqual(RoomIslandRules.events(from: recording, to: paused, counted: false).map(\.title), ["Recording paused"])
        XCTAssertEqual(RoomIslandRules.events(from: paused, to: recording, counted: false).map(\.title), ["Recording resumed"])
        let sharing = model { $0.iAmSharing = true }
        XCTAssertEqual(RoomIslandRules.events(from: before, to: sharing, counted: false).map(\.title), ["Sharing your screen"])
        XCTAssertEqual(RoomIslandRules.events(from: sharing, to: before, counted: false).map(\.title), ["Screen sharing stopped"])
        let lost = model { $0.problem = RoomProblem(kind: .offline, text: "Offline", button: "OK") }
        XCTAssertEqual(RoomIslandRules.events(from: lost, to: before, counted: false).map(\.title), ["The connection is back"])
    }

    // MARK: The desk

    func testNewsGoesByItselfAndHoldsWhileItIsPointedAt() {
        var desk = RoomIslandDesk()
        let m = model { $0.toast = RoomToast(text: "Link copied", button: "OK") }
        desk.take(m, at: 0)
        XCTAssertEqual(desk.card?.title, "Link copied")
        XCTAssertNil(desk.tick(at: 1, showing: true, held: false))
        XCTAssertNil(desk.tick(at: 10, showing: true, held: true), "pointed at: it waits")
        XCTAssertNil(desk.tick(at: 11, showing: true, held: false))
        XCTAssertEqual(desk.tick(at: 13, showing: true, held: false), .toast)
        desk.take(m, at: 13)
        XCTAssertNil(desk.card, "not said twice")
    }

    func testNewsStaysLongerWhileVoiceOverReadsIt() {
        var desk = RoomIslandDesk()
        desk.take(model { $0.toast = RoomToast(text: "Link copied", button: "OK") }, at: 0)
        _ = desk.tick(at: 0, showing: true, held: false, voiceOver: true)
        XCTAssertNil(desk.tick(at: 8, showing: true, held: false, voiceOver: true))
        XCTAssertEqual(desk.tick(at: 10, showing: true, held: false, voiceOver: true), .toast)
    }

    func testNewsPassesOverAStandingCardButNotOverAnUrgentOne() {
        var desk = RoomIslandDesk()
        var m = model { $0.knocks = [maya] }
        desk.take(m, at: 0)
        XCTAssertEqual(desk.card?.key, "door|maya")
        m.recording = RoomTake(seconds: 0)
        desk.take(m, at: 1)
        XCTAssertEqual(desk.card?.title, "Recording")
        _ = desk.tick(at: 1, showing: true, held: false)
        _ = desk.tick(at: 4.5, showing: true, held: false)
        XCTAssertEqual(desk.card?.key, "door|maya", "the question is back until it is answered")
        m.problem = urgent
        m.recording?.paused = true
        desk.take(m, at: 5)
        XCTAssertEqual(desk.card?.title, urgent.text)
    }

    func testNewsThatWaitedTooLongIsNotSaid() {
        var desk = RoomIslandDesk()
        var m = model { $0.problem = urgent }
        desk.take(m, at: 0)
        m.recording = RoomTake(seconds: 0)
        desk.take(m, at: 1)
        _ = desk.tick(at: 22, showing: true, held: false)
        m.problem = nil
        desk.take(m, at: 23)
        XCTAssertNil(desk.card)
    }

    // MARK: The x

    private var everyCard: [IslandCard] {
        var audience = RoomAudience()
        audience.ask = DisplayAsk(id: "tv", name: "LG TV")
        let knocks = [maya, RoomKnock(id: "ravi", name: "Ravi", detail: "")]
        let models = [
            model { $0.problem = self.urgent; $0.knocks = [self.maya]; $0.laptopAsking = "Ravi"; $0.cableAsking = "Ravi" },
            model { $0.knocks = knocks; $0.callOnAgain = true; $0.slideShowOffer = true; $0.audience = audience },
            model { $0.knocks = [RoomKnock(id: "a", name: "A", detail: "", lettingIn: true)] },
            model { $0.problem = RoomProblem(kind: .recordFailed, text: "No", button: "Try again", second: "OK") },
            model { $0.problem = RoomProblem(kind: .guestLost, text: "Ravi left", button: "OK") },
            model { $0.toast = RoomToast(text: "Link copied", button: "OK") },
            model { $0.toast = RoomToast(text: "Moved", button: RoomIslandSaid.undo, passes: true) },
        ]
        let recording = model { $0.recording = RoomTake(seconds: 0) }
        return models.flatMap { RoomIslandRules.standing($0) + RoomIslandRules.news($0) }
            + RoomIslandRules.events(from: model(), to: recording, counted: false)
    }

    func testEveryCardHasAnXOrNotNowOrIsBusyAndNeverTwoWaysOut() {
        XCTAssertGreaterThan(everyCard.count, 12)
        for card in everyCard {
            let notNow = card.buttons.contains { $0.label == RoomIslandSaid.notNow }
            let busy = card.buttons.contains { $0.busy }
            XCTAssertEqual(card.close != nil, !notNow && !busy, card.key)
            XCTAssertFalse(card.buttons.contains { $0.label == "OK" || $0.label == "Later" }, card.key)
        }
    }

    func testNoXTurnsAnyoneAwayOrLetsThemIn() {
        for card in everyCard where card.key.hasPrefix("door|") {
            if case .run(let press) = card.close { XCTFail("\(card.key) runs \(press)") }
        }
    }

    func testTheXRunsTheCardsOwnPressWhereItHadOne() {
        XCTAssertEqual(RoomIslandRules.standing(model { $0.callOnAgain = true }).first?.close, .run(.closeCallOnAgain))
        let failed = model { $0.problem = RoomProblem(kind: .recordFailed, text: "No", button: "Try again", second: "OK") }
        let card = RoomIslandRules.standing(failed).first
        XCTAssertEqual(card?.buttons.map(\.label), ["Try again"])
        XCTAssertEqual(card?.close, .run(.dismissProblem))
    }

    func testAClosedDoorStaysClosedUntilSomebodyNewComes() {
        var desk = RoomIslandDesk()
        var m = model { $0.knocks = (1...3).map { RoomKnock(id: "\($0)", name: "P\($0)", detail: "") } }
        desk.take(m, at: 0)
        XCTAssertNil(desk.close(desk.card?.key ?? "", at: 0), "nobody is turned away")
        XCTAssertNil(desk.card)
        m.knocks.removeLast()
        desk.take(m, at: 1)
        _ = desk.tick(at: 2, showing: false, held: false)
        XCTAssertNil(desk.card, "one left: nobody new")
        m.knocks.append(RoomKnock(id: "4", name: "P4", detail: ""))
        desk.take(m, at: 3)
        _ = desk.tick(at: 4, showing: false, held: false)
        XCTAssertEqual(desk.card?.key, "door|1,2,4")
    }

    func testWhatWasClosedIsSaidAgainTheNextTimeItHappens() {
        var desk = RoomIslandDesk()
        let m = model { $0.problem = self.urgent }
        desk.take(m, at: 0)
        XCTAssertEqual(desk.close(desk.card?.key ?? "", at: 0), .dismissProblem)
        desk.take(m, at: 1)
        XCTAssertNil(desk.card, "put away while it is still so")
        desk.take(model(), at: 2)
        desk.take(m, at: 3)
        _ = desk.tick(at: 4, showing: false, held: false)
        XCTAssertEqual(desk.card?.title, urgent.text)
    }

    func testAClosedMessageWithAButtonIsSaidAgainWhenItIsSaidAgain() {
        var desk = RoomIslandDesk()
        var m = model { $0.toast = RoomToast(text: "No screen", button: "Open Settings"); $0.toastsSaid = 1 }
        desk.take(m, at: 0)
        XCTAssertNil(desk.close(desk.card?.key ?? "", at: 0))
        desk.take(m, at: 1)
        XCTAssertNil(desk.card)
        m.toastsSaid = 2
        desk.take(m, at: 2)
        _ = desk.tick(at: 3, showing: false, held: false)
        XCTAssertEqual(desk.card?.title, "No screen")
    }

    func testClosingNewsBringsTheNextAtOnceAndOnlyHidesIt() {
        var desk = RoomIslandDesk()
        var m = model { $0.toast = RoomToast(text: "Moved", button: RoomIslandSaid.undo, passes: true) }
        desk.take(m, at: 0)
        m.recording = RoomTake(seconds: 0)
        desk.take(m, at: 0)
        XCTAssertNil(desk.close(desk.card?.key ?? "", at: 0), "Undo is not pressed")
        XCTAssertEqual(desk.card?.title, "Recording")
        desk.take(m, at: 1)
        XCTAssertEqual(desk.card?.title, "Recording", "the closed one is not said again")
    }

    func testAnXMeantForAnotherCardDoesNothing() {
        var desk = RoomIslandDesk()
        desk.take(model { $0.callOnAgain = true }, at: 0)
        XCTAssertNil(desk.close("slideShow", at: 0))
        XCTAssertEqual(desk.card?.key, "callOnAgain")
    }

    // MARK: How long

    func testHowLongNewsStays() {
        func seconds(_ toast: RoomToast) -> TimeInterval? { RoomIslandRules.news(model { $0.toast = toast }).first?.seconds }
        XCTAssertEqual(seconds(RoomToast(text: "Use it there too", button: "Use", passes: true)), 4)
        XCTAssertEqual(seconds(RoomToast(text: "Moved", button: RoomIslandSaid.undo, passes: true)), 6)
        XCTAssertEqual(seconds(RoomToast(text: "Saved", button: RoomClipRules.showButton, passes: true, still: true)), 4)
        XCTAssertEqual(seconds(RoomToast(text: "Link copied", button: "OK")), 3)
        XCTAssertEqual(seconds(RoomToast(text: String(repeating: "word ", count: 12), button: "OK")), 4)
    }

    func testTheTwoSuggestionsThatStayedNowGoAfterEightSecondsShown() {
        let cases: [(RoomModel, IslandCardPress)] = [(model { $0.slideShowOffer = true }, .keepWindow),
                                                      (model { $0.callOnAgain = true }, .closeCallOnAgain)]
        for (m, press) in cases {
            var desk = RoomIslandDesk()
            desk.take(m, at: 0)
            _ = desk.tick(at: 0, showing: true, held: false)
            XCTAssertNil(desk.tick(at: 5, showing: true, held: false))
            XCTAssertNil(desk.tick(at: 50, showing: false, held: false), "not shown: its time waits")
            XCTAssertNil(desk.tick(at: 60, showing: true, held: true), "pointed at")
            XCTAssertNil(desk.tick(at: 62, showing: true, held: false))
            XCTAssertEqual(desk.tick(at: 64, showing: true, held: false), press)
            XCTAssertNil(desk.card)
        }
    }

    func testASuggestionStaysThreeTimesAsLongForVoiceOver() {
        var desk = RoomIslandDesk()
        desk.take(model { $0.callOnAgain = true }, at: 0)
        _ = desk.tick(at: 0, showing: true, held: false, voiceOver: true)
        XCTAssertNil(desk.tick(at: 23, showing: true, held: false, voiceOver: true))
        XCTAssertEqual(desk.tick(at: 25, showing: true, held: false, voiceOver: true), .closeCallOnAgain)
    }

    // MARK: A plugged-in display

    func testAKnownDisplayIsShownAgainWithOnePress() {
        let ask = DisplayAsk(id: "tv", name: "DELL S2725QC", last: .audience(layout: "room"))
        let card = RoomIslandRules.display(ask, picking: nil, setup: RoomSetup())
        XCTAssertEqual(card.title, "Show the Audience screen again?")
        XCTAssertEqual(card.detail, "DELL S2725QC")
        XCTAssertEqual(card.buttons.map(\.label), ["Show it", "Something else", "Not now"])
        XCTAssertEqual(card.buttons.map(\.press),
                       [.displayShow("tv", role: "audience"), .displayPick("tv"), .displayNotNow("tv")])
        XCTAssertFalse(card.grid)
    }

    func testSomethingElseAndANewDisplayShowTheSameChoices() {
        let known = DisplayAsk(id: "tv", name: "LG TV", last: .audience(layout: "room"))
        let choices = RoomIslandRules.display(known, picking: "tv", setup: RoomSetup())
        XCTAssertTrue(choices.grid)
        XCTAssertEqual(choices.title, RoomDisplaysRules.question)
        XCTAssertEqual(choices.buttons.filter(\.chosen).map(\.press), [.displayShow("tv", role: "audience")])
        XCTAssertEqual(choices.buttons.last?.press, .displayLater("tv"))
        let new = RoomIslandRules.display(DisplayAsk(id: "tv", name: "LG TV"), picking: nil, setup: RoomSetup())
        XCTAssertEqual(new.buttons.map(\.label), choices.buttons.map(\.label))
        XCTAssertTrue(new.buttons.allSatisfy { !$0.chosen })
        XCTAssertEqual(new.buttons.map(\.label).dropLast(),
                       RoomDisplayOptions.screens(RoomSetup()).map(\.title)[...])
    }

    func testChoicesThatDoNotFitThreeRowsEndWithMore() {
        let options = (1...9).map { IslandCard.Button(label: "A long screen name \($0)", press: .seeDoor) }
        let later = IslandCard.Button(label: "Not now", press: .displayLater("tv"))
        let fitted = RoomIslandRules.fitted(options, then: later)
        XCTAssertEqual(fitted.last?.press, .seeDisplays)
        XCTAssertEqual(fitted.last?.label, "More")
        XCTAssertLessThanOrEqual(RoomIslandRules.rows(fitted.map(\.label)), 3)
        XCTAssertTrue(fitted.contains(later))
    }

    func testADisplayIsAskedOnTheIslandOnly() {
        var audience = RoomAudience()
        audience.ask = DisplayAsk(id: "tv", name: "LG TV")
        let m = model { $0.audience = audience }
        XCTAssertEqual(RoomIslandRules.standing(m).first?.key, "display|tv|choose")
        XCTAssertNil(m.card)
        XCTAssertFalse(m.asksShare)
    }

    // MARK: Which display, and never in a picture of ours

    func testTheIslandIsNeverOnADisplayTheAudienceSees() {
        func place(bar: UInt32? = nil, room: UInt32? = nil, audience: Set<UInt32> = [], present: [UInt32] = [1, 2, 3]) -> UInt32 {
            IslandPlace.display(bar: bar, room: room, main: 1, audience: audience, present: present)
        }
        XCTAssertEqual(place(bar: 3, room: 2), 3)
        XCTAssertEqual(place(room: 2), 2)
        XCTAssertEqual(place(), 1)
        XCTAssertEqual(place(bar: 2, audience: [2]), 1)
        XCTAssertEqual(place(audience: [1]), 2)
        XCTAssertEqual(place(audience: [1], present: [1]), 1, "no other display")
    }

    // MARK: Words

    func testLongWordsOpenOnAPressAndTheCardBecomesPressable() {
        let long = IslandCard(key: "k", title: String(repeating: "word ", count: 20), symbol: "info")
        XCTAssertTrue(long.isLong)
        XCTAssertTrue(IslandContent.room(long).isInteractive)
        XCTAssertFalse(IslandContent.room(IslandCard(key: "k", title: "Recording paused", symbol: "pause")).isInteractive)
        XCTAssertTrue(IslandContent.room(IslandCard(key: "k", title: "Recording paused", symbol: "pause",
                                                    close: .putAway)).isInteractive, "its x is pressed")
    }
}
