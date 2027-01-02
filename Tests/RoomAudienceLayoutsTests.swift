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
        XCTAssertEqual(alone.map(\.title), ["Same as the room"])
        let withPicture = RoomAudienceLayouts.cards({ var f = facts(); f.picture = true; return f }(), chosen: .room,
                                                    own: [], picture: "a1")
        XCTAssertEqual(withPicture.map(\.title), ["Same as the room", "Picture"])
        var seen = facts(sharing: true, chat: true)
        seen.picture = true
        let shared = RoomAudienceLayouts.cards(seen, chosen: .room, own: [layout("Mine", [.screen])], picture: "a1")
        XCTAssertEqual(shared.map(\.title), ["Same as the room", "Auto", "Screen", "Screen + chat", "Chat", "Picture", "Mine"])
        let chosen = RoomAudienceLayouts.cards(facts(), chosen: .parts([.questions]), own: [])
        XCTAssertEqual(chosen.map(\.title), ["Same as the room", "Questions"], "the chosen one stays")
    }

    func testWithNothingOpenAllButWhatTheRoomCanNeverHave() {
        let all = RoomAudienceLayouts.cards(nil, chosen: .room, own: [], picture: "a1")
        XCTAssertEqual(all.map(\.title), ["Same as the room", "Auto", "Same as recording", "Screen", "Screen + chat", "Screen + people",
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

/// One way to choose a layout on every screen (day 31): the same order, the same foot, and Save on the screen the
/// editor was opened for.
final class RoomLayoutPlacesTests: XCTestCase {
    private let mine = RoomOwnLayout(id: "o", name: "Mine",
                                     parts: [RoomLayoutPart(role: .chat, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))])

    func testReadyMadeFirstThenYourOwnEverywhere() {
        let audience = RoomAudienceLayouts.cards(nil, chosen: .room, own: [mine])
        XCTAssertEqual(audience.first?.layout, .room)
        XCTAssertEqual(audience.last?.layout, .own("o"))
        let recording = RoomRecordingViewRules.inOrder(RoomRecordingViewRules.cards(screen: true),
                                                       own: [RoomRecordingViewRules.card(mine)])
        XCTAssertEqual(recording.first?.mode, .auto)
        XCTAssertEqual(recording.last?.mode, .own("o"))
        let screen = RoomMineLayouts.cards(RoomMyScreen(id: "mine2"), own: [mine], questions: false)
        XCTAssertEqual(screen.first?.preset, .galleryChat)
        XCTAssertEqual(screen.last?.own, "o")
        XCTAssertEqual(screen.filter(\.chosen).map(\.preset), [.galleryChat])
        let own = RoomMineLayouts.cards(RoomMyScreen(id: "mine2", pieces: [.chat], own: "o"), own: [mine],
                                        questions: false)
        XCTAssertEqual(own.filter(\.chosen).map(\.own), ["o"])
    }

    func testTheSameFootInTheSameOrder() throws {
        XCTAssertEqual(RoomLayoutFootPress.offered(edit: true, reset: true).map(\.title),
                       ["Make your own", "Edit layout", "Reset layouts"])
        XCTAssertEqual(RoomLayoutFootPress.offered(edit: false, reset: false), [.make])
        XCTAssertTrue(RoomLayoutFootPress.edits("Edit"))
        XCTAssertTrue(RoomLayoutFootPress.edits("Edit a copy"))
        XCTAssertFalse(RoomLayoutFootPress.edits("Duplicate"))
        // Every place draws that one foot, and no other way to make one.
        let rooms = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms")
        for file in ["Recording/RoomRecordingPanel", "People/AudiencePanel", "People/DisplaysPanel",
                     "After/RoomSettingsAudience", "After/RoomSettingsView", "After/RoomSettingsPeopleSee"] {
            let text = try String(contentsOf: rooms.appendingPathComponent("\(file).swift"), encoding: .utf8)
            XCTAssertTrue(text.contains("RoomLayoutFoot(tiles:"), file)
            XCTAssertFalse(text.contains("RoomMakeYourOwn"), file)
        }
    }

    /// New or changed, Save puts it on the screen the editor was opened for.
    func testSaveLandsOnTheScreenItWasOpenedFor() {
        var landed: [String] = []
        var actions = RoomActions()
        actions.chooseRecordingMode = { landed.append("recording \($0.kept)") }
        actions.setup.layout = { landed.append("kept recording \($0.kept)") }
        actions.audience.choose = { landed.append("audience \($0.word)") }
        actions.setup.audienceLayout = { landed.append("kept audience \($0.word)") }
        actions.choosePictureLayout = { landed.append("participants \($0 ?? "")") }
        actions.setup.pictureLayout = { landed.append("kept participants \($0 ?? "")") }
        actions.audience.editScreen = {
            if case .layout(let id, _, let own) = $0 { landed.append("\(id) \(own ?? "")") }
        }
        actions.audience.savedLayout = { _, _ in landed.append("offered") }
        func save(_ place: RoomLayoutPlace, isNew: Bool = false, settings: Bool = false, screen: String? = nil) -> [String] {
            var request = RoomLayoutEditRequest(room: UUID(), layout: mine, isNew: isNew, fromSettings: settings,
                                                place: place, shape: 16.0 / 9)
            request.screen = screen
            landed = []
            request.put(mine, actions, settings: settings)
            return landed
        }
        let mode = RoomRecordingMode.own("o").kept
        XCTAssertEqual(save(.recording), ["recording \(mode)"])
        XCTAssertEqual(save(.recording, isNew: true), ["recording \(mode)", "offered"])
        XCTAssertEqual(save(.recording, settings: true), ["kept recording \(mode)"])
        XCTAssertEqual(save(.audience), ["audience own:o"])
        XCTAssertEqual(save(.audience, isNew: true, settings: true), ["kept audience own:o"])
        XCTAssertEqual(save(.participants), ["participants own:o"])
        XCTAssertEqual(save(.participants, settings: true), ["kept participants own:o"])
        XCTAssertEqual(save(.mine, screen: "mine2"), ["mine2 o"])
        XCTAssertEqual(save(.mine, settings: true, screen: "mine"), ["mine o"])
        // Another layout changed while the recording runs: the recording stays as it is.
        var other = RoomLayoutEditRequest(room: UUID(), layout: mine, isNew: false, place: .recording)
        other.staysOff = true
        landed = []
        other.put(mine, actions, settings: false)
        XCTAssertEqual(landed, [])
    }
}
