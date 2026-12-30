//
//  RoomAudienceLayoutsTests.swift
//  Greenroom Rooms
//
//  The audience screen chosen like the recording: its tiles, Auto\u{2019}s holds, what a room keeps, the layout a
//  recording that follows it records, and that the two never follow each other.
//

import XCTest

final class RoomAudienceLayoutsTests: XCTestCase {
    private func facts(sharing: Bool = false, remote: Bool = false, chat: Bool = false, questionUp: Bool = false,
                       questions: Bool = false) -> RoomAudienceFacts {
        var f = RoomAudienceFacts()
        f.roomPicture = true; f.sharing = sharing; f.remote = remote; f.people = remote; f.chat = chat
        f.questionsOn = questions || questionUp; f.questionUp = questionUp
        return f
    }

    private func layout(_ id: String, _ roles: [RoomLayoutRole]) -> RoomOwnLayout {
        RoomOwnLayout(id: id, name: id, parts: roles.map {
            RoomLayoutPart(role: $0, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))
        })
    }

    // MARK: Kept

    func testEveryLayoutIsKeptAndAnOldRoomReadsAsBefore() throws {
        for wanted: RoomAudienceLayout in [.room, .auto, .recording, .own("a"), .parts([.chat, .people]), .parts([])] {
            var show = RoomAudienceShow()
            show.layout = wanted
            XCTAssertEqual(show.layout, wanted)
            XCTAssertEqual(try JSONDecoder().decode(RoomAudienceShow.self, from: JSONEncoder().encode(show)).layout, wanted)
            XCTAssertEqual(RoomAudienceLayout(word: wanted.word), wanted)
        }
        let old = Data(#"{"parts":["chat","people"],"rooms":true}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(RoomAudienceShow.self, from: old).layout, .parts([.chat, .people]))
    }

    func testChangingThePartsIsAChoiceOfParts() {
        var show = RoomAudienceShow()
        show.layout = .auto
        show.wanted.remove(.picture)
        XCTAssertEqual(show.layout, .auto, "nothing was changed")
        show.wanted.insert(.picture)
        XCTAssertEqual(show.layout, .parts([.picture]))
    }

    // MARK: Tiles

    func testOnlyWhatCanShowSomethingIsOffered() {
        let alone = RoomAudienceLayouts.cards(facts(), chosen: .room, own: [])
        XCTAssertEqual(alone.map(\.title), ["Picture"])
        let shared = RoomAudienceLayouts.cards(facts(sharing: true, chat: true), chosen: .room, own: [layout("Mine", [.screen])])
        XCTAssertEqual(shared.map(\.title), ["Auto", "Mine", "Screen", "Screen + chat", "Chat", "Picture"])
        let chosen = RoomAudienceLayouts.cards(facts(), chosen: .parts([.questions]), own: [])
        XCTAssertEqual(chosen.map(\.title), ["Questions", "Picture"], "the chosen one stays")
    }

    func testWithNothingOpenAllButWhatTheRoomCanNeverHave() {
        let all = RoomAudienceLayouts.cards(nil, chosen: .room, own: [])
        XCTAssertEqual(all.map(\.title), ["Auto", "Same as recording", "Screen", "Screen + chat", "Screen + people",
                                          "People", "Chat", "Questions", "Picture"])
        let never = RoomAudienceLayouts.never(separate: false, questions: false)
        XCTAssertFalse(RoomAudienceLayouts.cards(nil, chosen: .room, own: [], never: never).map(\.title)
            .contains { ["Same as recording", "Questions"].contains($0) })
    }

    func testAKeptSetThatIsNoPresetHasATileOfItsOwn() {
        let cards = RoomAudienceLayouts.cards(facts(), chosen: .parts([.chat, .people]), own: [])
        XCTAssertEqual(cards.last?.title, "People + chat")
        XCTAssertEqual(cards.last?.layout, .parts([.chat, .people]))
        XCTAssertFalse(cards.last?.tiles.isEmpty ?? true)
    }

    // MARK: Auto

    func testAutoPutsARemoteTalkerBesideTheScreenAndHoldsThem() {
        var auto = RoomAudienceAuto()
        let seen = facts(sharing: true, remote: true)
        func step(_ talking: Set<String>, _ now: TimeInterval) -> Set<RoomAudiencePart> {
            auto.parts(seen, talking: talking, question: false, now: now, present: ["a", "b"])
        }
        XCTAssertEqual(step(["a"], 0), [.sharedScreen])
        XCTAssertEqual(auto.wakes(after: 0), 1)
        XCTAssertEqual(step(["a"], 1), [.sharedScreen, .people])
        XCTAssertEqual(auto.person, "a")
        XCTAssertEqual(step([], 6), [.sharedScreen, .people], "stays six seconds after they stop")
        XCTAssertEqual(step(["b"], 6.5), [.sharedScreen, .people])
        XCTAssertEqual(auto.person, "a")
        XCTAssertEqual(step(["b"], 7.6), [.sharedScreen, .people])
        XCTAssertEqual(auto.person, "b")
        XCTAssertEqual(step([], 14), [.sharedScreen])
    }

    func testAutoWithoutAScreen() {
        var auto = RoomAudienceAuto()
        XCTAssertEqual(auto.parts(facts(remote: true), talking: [], question: false, now: 0), [.people])
        XCTAssertEqual(auto.parts(facts(), talking: [], question: false, now: 1), [.room])
        XCTAssertEqual(auto.parts(facts(questionUp: true), talking: [], question: true, now: 2), [.room, .questions])
    }

    // MARK: Following

    func testASetOfPartsBecomesALayoutWithTheSamePlaces() {
        let made = RoomAudienceLayouts.asLayout([.sharedScreen, .chat, .code])
        XCTAssertEqual(made.parts.map(\.role), ["screen", "chat"], "the code is not recorded")
        XCTAssertEqual(made, RoomAudienceLayouts.asLayout([.sharedScreen, .chat, .code]), "the same value each time")
        let page = AudienceScreenLayout.arrange(page: CGSize(width: 1920, height: 1080), parts: [.sharedScreen, .chat],
                                                people: 9, aspect: 16.0 / 9)
        XCTAssertEqual(made.parts[0].rect.x, Double(page.screen!.minX / 1920), accuracy: 0.001)
        XCTAssertEqual(made.parts[1].rect.w, Double(page.chat!.width / 1920), accuracy: 0.001)
        XCTAssertEqual(RoomAudienceLayouts.asLayout([.sharedScreen, .people], people: 1).parts.map(\.role),
                       ["screen", "talking"])
    }

    func testTheSameAsTheRoomIsYourView() {
        XCTAssertNil(RoomAudienceLayouts.recorded(.room, showing: [.room], own: []))
        XCTAssertNil(RoomAudienceLayouts.recorded(.auto, showing: [.room], own: []))
        let own = layout("a", [.screen, .code])
        let made = RoomAudienceLayouts.recorded(.own("a"), showing: [], own: [own])
        XCTAssertEqual(made?.parts.map(\.role), ["screen"])
        XCTAssertEqual(made?.id, RoomAudienceLayouts.followID)
    }

    func testTheEngineIsNeverGivenFollowing() {
        var choice = RoomViewChoice()
        choice.mode = .audience
        choice.separate = true
        XCTAssertFalse(choice.forProgram.separate)
        XCTAssertEqual(choice.forProgram.mode, .auto)
        choice.followed = RoomAudienceLayouts.asLayout([.chat])
        XCTAssertTrue(choice.forProgram.separate)
        XCTAssertEqual(choice.forProgram.own?.parts.map(\.role), ["chat"])
    }

    // MARK: Never a circle

    private func room(_ setup: RoomSetup) -> SavedRoom {
        var room = SavedRoom(name: "Class")
        room.setup = setup
        return room
    }

    func testTheOneJustPressedFollowsAndTheOtherKeepsWhatItShowed() {
        var setup = RoomSetup()
        setup.separateRecording = true
        setup.recordingLayout = .audience
        setup.audience.layout = .parts([.sharedScreen, .chat])
        let result = RoomChangeRules.apply([.audienceLayout(.recording)], to: room(setup), RoomChangeFacts())
        let now = result.room.setup!
        XCTAssertEqual(now.audience.layout, .recording)
        XCTAssertEqual(now.ownLayouts.map(\.name), ["Screen + chat"])
        XCTAssertEqual(now.recordingLayout, now.ownLayouts[0].mode)

        setup.audience.layout = .recording
        setup.recordingLayout = .screenOnly
        let other = RoomChangeRules.apply([.recordingLayout(.audience)], to: room(setup), RoomChangeFacts()).room.setup!
        XCTAssertEqual(other.recordingLayout, .audience)
        XCTAssertEqual(other.audience.layout, .parts([.sharedScreen]))
    }

    func testFollowingYourViewLeavesTheScreenAsTheRoom() {
        var setup = RoomSetup()
        setup.recordingLayout = .audience
        setup.audience.layout = .recording
        let now = RoomChangeRules.apply([.separateRecording(true)], to: room(setup), RoomChangeFacts()).room.setup!
        XCTAssertEqual(now.audience.layout, .room)
    }

    func testADeletedLayoutLeavesBothSides() {
        var setup = RoomSetup()
        setup.ownLayouts = [layout("a", [.screen])]
        setup.recordingLayout = .own("a")
        setup.audience.layout = .own("a")
        RoomSetupRules.delete(layout: "a", &setup)
        XCTAssertEqual(setup.recordingLayout, .auto)
        XCTAssertEqual(setup.audience.layout, .room)
    }

    func testALayoutWithTheCodeIsNotForTheRecording() {
        var setup = RoomSetup()
        setup.ownLayouts = [layout("a", [.screen, .code])]
        let result = RoomChangeRules.apply([.recordingLayout(.own("a"))], to: room(setup), RoomChangeFacts())
        XCTAssertEqual(result.done, [])
        XCTAssertFalse(RoomRecordingViewRules.offer(.init(others: 1), chosen: nil, own: setup.ownLayouts).own
            .contains { $0.mode == .own("a") })
    }

    // MARK: Right after making one

    func testTheOtherSideIsOfferedOnlyWhereItWouldChangeSomething() {
        var setup = RoomSetup()
        let made = layout("a", [.screen])
        XCTAssertNil(RoomAudienceLayouts.offer(made, fromAudience: false, setup), "no audience screen")
        setup.uses = RoomScreenUses(audience: true)
        XCTAssertEqual(RoomAudienceLayouts.offer(made, fromAudience: false, setup)?.button, "Use on the audience screen too")
        setup.audience.layout = .own("a")
        XCTAssertNil(RoomAudienceLayouts.offer(made, fromAudience: false, setup))
        XCTAssertEqual(RoomAudienceLayouts.offer(made, fromAudience: true, setup)?.words, "Saved: a")
        XCTAssertNil(RoomAudienceLayouts.offer(layout("b", [.code]), fromAudience: true, setup))
    }

    func testTheRecordingOffersTheScreenSecond() {
        let offer = RoomRecordingViewRules.offer(.init(others: 2), chosen: nil, audience: [])
        XCTAssertEqual(RoomRecordingViewRules.inOrder(offer.cards, own: offer.own).prefix(2).map(\.mode), [.auto, .audience])
        XCTAssertFalse(RoomRecordingViewRules.offer(.init(others: 2), chosen: nil).cards.contains { $0.mode == .audience })
    }
}
