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
    }
}
