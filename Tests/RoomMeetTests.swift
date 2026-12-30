import XCTest

/// Where the day's features meet (plans/rooms/briefs/day-26-where-they-meet.md, part M).
@MainActor final class RoomMeetTests: XCTestCase {
    private let lg = DisplayAsk(id: "lg", name: "LG TV")

    private func room(share: Bool = false, knock: Bool = false, screen: Bool = false) throws -> RoomModel {
        var m = try XCTUnwrap(SampleRoomStore(state: "room-remote-people").current)
        m.cardOpen = false
        m.knocks = knock ? [RoomKnock(id: "maya", name: "Maya", detail: "Waiting to come in")] : []
        if share { m.shareAsk = RoomShareCard(title: RoomShareAsk.question, main: .share, others: [.notNow]) }
        var audience = RoomAudience()
        if screen { (audience.ask, audience.hasNewScreen) = (lg, true) }
        m.audience = audience
        return m
    }

    private func bar(_ m: RoomModel) -> RoomBarCard? { RoomBarCard.current(m, seenQuestions: Set(m.questions.map(\.id))) }

    // MARK: 5, one question at a time

    func testNewScreenPressedUnderTheShareCardOpensThePanel() throws {
        let desk = FakeDesk()
        let screens = RoomAudienceScreens(desk: desk)
        desk.audience = { [unowned screens] in screens.audienceScreens }
        desk.plugged = ["a"]
        desk.roomIsOpen = true
        screens.open(UUID(), setup: RoomSetup())
        screens.follow(up: true)
        desk.pass(1)
        XCTAssertNotNil(screens.rules.question, "the new screen is asked about")
        screens.openCard()
        var m = try room(share: true)
        var audience = RoomAudience()
        screens.write(into: &audience)
        m.audience = audience
        XCTAssertEqual(m.card, .audience, "a press that does nothing")
    }

    func testTheDoorComesBeforeTheShareCardAndTheShareCardBeforeAScreen() throws {
        var m = try room(share: true, knock: true, screen: true)
        XCTAssertEqual(bar(m), .door(m.knocks[0]))
        XCTAssertEqual(m.card, .knock)
        m.knocks = []
        XCTAssertEqual(bar(m), m.shareAsk.map(RoomBarCard.shareAsk))
        m.shareAsk = nil
        XCTAssertEqual(bar(m), .screen(lg))
    }

    func testNothingLandsOnTheCountDown() throws {
        for (share, knock, screen) in [(true, false, false), (false, true, false), (false, false, true)] {
            var m = try room(share: share, knock: knock, screen: screen)
            m.countdown = 3
            XCTAssertNil(bar(m))
            XCTAssertNotEqual(m.card, .knock)
            XCTAssertNil(m.doorNotice(on: .settings))
        }
    }

    // MARK: 4, your own web console

    func testYourOwnWebPageIsNobodyToPutOut() {
        let mine = CoHostRules.Person(id: "1", name: "Ada", kind: "phone", label: "Ada \u{00B7} phone",
                                      connected: true,
                                      role: CoHostRules.roleOperator, isOwner: true)
        let theirs = CoHostRules.Person(id: "2", name: "Lee", kind: "desktop", label: "Lee", connected: true,
                                        role: "moderator")
        XCTAssertEqual(RoomPeopleHere.helpers([mine, theirs]), ["Lee"])
        XCTAssertTrue(RoomPeopleHere(helpers: RoomPeopleHere.helpers([mine])).isEmpty)
    }

    // MARK: 7, the link you sent

    func testTheClosingQuestionSpeaksOfTheLinkYouSentOnlyWhenOneWas() {
        let words = RoomSessionRules.closeWords(meeting: true, linkKept: true, recording: false, here: [])
        XCTAssertEqual(words.title, "End the room?", "it keeps asking")
        XCTAssertFalse(words.text.contains("link you sent"), words.text)
    }

    func testALinkCopiedOrSentThisVisitIsSpokenOf() {
        let sent = RoomSessionRules.closeWords(meeting: true, linkKept: true, recording: false, here: [], linkSent: true)
        XCTAssertEqual(sent.text, "Nobody else is here. The link you sent stops working until you open the room again.")
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let visit = RoomVisit(engine: FakeRoom(), library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertFalse(visit.state.sentALink)
        var mail = RoomGuestMailState()
        _ = mail.send("a@b.co", to: ["a@b.co"])
        visit.state.guestMail = mail
        XCTAssertFalse(visit.state.sentALink, "still sending")
        mail.finished("a@b.co", .sent)
        visit.state.guestMail = mail
        XCTAssertTrue(visit.state.sentALink)
    }

    // MARK: The order itself

    func testTheOrder() {
        XCTAssertEqual(RoomAsking.front(door: true, share: true, screen: true, countingDown: false), .door)
        XCTAssertEqual(RoomAsking.front(door: false, share: true, screen: true, countingDown: false), .share)
        XCTAssertEqual(RoomAsking.front(door: false, share: false, screen: true, countingDown: false), .screen)
        XCTAssertNil(RoomAsking.front(door: true, share: true, screen: true, countingDown: true))
        XCTAssertNil(RoomAsking.front(door: false, share: false, screen: false, countingDown: false))
    }

    func testADisplaysQuestionWaitsOnEveryPageBehindTheShareAndTheCountDown() throws {
        for page: RoomsPage in [.room, .roomSettings, .watch, .settings, .recordings] {
            var m = try room(share: true, screen: true)
            XCTAssertFalse(m.showsScreenQuestion(on: page), "\(page)")
            m.shareAsk = nil
            XCTAssertTrue(m.showsScreenQuestion(on: page), "\(page)")
            m.countdown = 2
            XCTAssertFalse(m.showsScreenQuestion(on: page), "\(page)")
        }
    }

    func testADoorClosedWithItsCardNoLongerHoldsTheOthersInTheRoom() throws {
        var m = try room(share: true, knock: true)
        m.doorSeen = ["maya"]
        XCTAssertEqual(m.asking, .share)
        XCTAssertEqual(m.asking(on: .settings), .door, "its small card there cannot be closed")
    }
}
