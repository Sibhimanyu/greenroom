import XCTest

/// "Describe it": only screens are drawn and named, by their role; a device's name is read as the screen it has.
final class RoomSpokenDisplaysTests: XCTestCase {
    // Made-up rooms and displays.
    private static func display(_ id: String, _ name: String, x: Double, width: Double = 1920, height: Double = 1080)
        -> RoomSpokenDisplay {
        RoomSpokenDisplay(identity: ScreenIdentity(uuid: id, name: name, vendor: 1, model: UInt32(id.count), serial: UInt32(x + 5000)),
                          x: x, width: width, height: height)
    }
    private static let dell = display("dell", "DELL U2720Q", x: 1920, width: 2560, height: 1440)
    private static let lg = display("lg-tv", "LG TV", x: -1920)

    private func draft(_ displays: [RoomSpokenDisplay] = [], _ shows: [String: DisplayShow] = [:]) -> RoomSpokenDraft {
        var room = SavedRoom(name: "Physics")
        var setup = RoomSetup()
        setup.screens = displays.compactMap { d in shows[d.id].map { ScreenAnswer(identity: d.identity, show: $0) } }
        if !setup.screens.isEmpty {
            setup.uses = RoomScreenUses(audience: setup.screens.contains { $0.use == .audience },
                                        second: setup.screens.contains { $0.use == .people })
            setup.readScreens()
        }
        room.setup = setup
        var facts = RoomChangeFacts.forBuilder()
        facts.displays = displays
        return RoomSpokenDraft(base: room, facts: facts, editing: !shows.isEmpty)
    }

    private func after(_ start: RoomSpokenDraft, _ sentences: [String]) -> (RoomSpokenDraft, RoomSpokenDraft.State) {
        var draft = start
        for sentence in sentences { draft.say(sentence) }
        return (draft, draft.state())
    }

    private func roles(_ state: RoomSpokenDraft.State, _ screen: RoomLiveScreen) -> Set<RoomLayoutRole> {
        Set((state.screens[screen] ?? []).compactMap(\.known))
    }

    private func room(_ draft: RoomSpokenDraft) -> RoomSetup {
        RoomChangeRules.apply(draft.changes, to: draft.base, draft.facts, confirmed: true).room.setup ?? RoomSetup()
    }

    // MARK: Screens by role

    func testMyScreenByWhatPeopleCallIt() {
        for said in ["chat on my screen", "um, put the chat on my screen", "I want the chat on my monitor",
                     "a screen for me with the chat", "chat on my display", "my screen should have the chat",
                     "give me the chat on a second screen for me", "on my private screen, just the chat",
                     "a second screen for me with the chat"] {
            let (d, state) = after(draft(), [said])
            XCTAssertEqual(roles(state, .display), [.chat], said)
            XCTAssertNil(state.screens[.display2], said)
            XCTAssertEqual(state.titles[.display], "My screen", said)
            XCTAssertEqual(room(d).uses?.second, true, said)
        }
    }

    func testDevicesPluggedInAreNeverDrawnOrNamed() {
        let (_, state) = after(draft([Self.dell, Self.lg]), ["chat on my screen, and another screen for me with questions"])
        XCTAssertEqual(state.titles[.display], "My screen")
        XCTAssertEqual(state.titles[.display2], "My second screen")
        XCTAssertEqual(roles(state, .display), [.chat])
        XCTAssertEqual(roles(state, .display2), [.question])
        XCTAssertFalse(state.titles.values.contains { $0.contains("DELL") || $0.contains("LG") })
    }

    func testMySecondScreen() {
        let (_, state) = after(draft(), ["Chat on my screen.", "Questions on my second screen."])
        XCTAssertEqual(roles(state, .display), [.chat])
        XCTAssertEqual(roles(state, .display2), [.question])
        // Asked for as a second screen before there was any, the words go on meaning it.
        let (_, again) = after(draft(), ["A second screen for me with chat.", "Questions on my second screen too."])
        XCTAssertNil(again.screens[.display2])
        XCTAssertEqual(roles(again, .display), [.chat, .question])
    }

    func testCallItAndSwap() {
        let (d, state) = after(draft(), ["Chat on my screen.", "Call it Chat screen."])
        XCTAssertEqual(state.titles[.display], "Chat screen")
        XCTAssertEqual(state.now.room.name, d.base.name, "the room keeps its name")
        XCTAssertEqual(room(d).myScreens.first?.name, "Chat screen")
        let (d2, more) = after(d, ["Everyone on the Chat screen too."])
        XCTAssertEqual(roles(more, .display), [.chat, .everyone], "\(d2.changes)")
        let (_, swapped) = after(draft(), ["Chat on my screen.", "Questions on my second screen.", "Swap my two screens."])
        XCTAssertEqual(roles(swapped, .display), [.question])
        XCTAssertEqual(roles(swapped, .display2), [.chat])
    }

    func testSameAsTheAudience() {
        let (_, state) = after(draft(), ["The audience screen gets the chat and questions.", "My screen is the same as the audience."])
        XCTAssertEqual(roles(state, .display), [.chat, .question])
        let (_, other) = after(draft(), ["Chat on my screen.", "Make the audience screen the same as my screen."])
        XCTAssertTrue(roles(other, .audience).contains(.chat))
    }

    func testWhichScreenOnlyWhenTwoCouldBeMeant() throws {
        let two = after(draft(), ["Chat on my screen.", "Questions on my second screen.", "The audience screen gets my slides."]).0
        let (_, state) = after(two, ["Add the gallery to my private screen."])
        XCTAssertNil(state.question, "my screen is a name")
        let (d, asked) = after(two, ["Gallery on the screen for me."])
        let question = try XCTUnwrap(asked.question)
        XCTAssertEqual(question.words, "Which screen: My screen or My second screen?")
        var pressed = d
        pressed.press(question.options[1].commands)
        XCTAssertTrue(roles(pressed.state(), .display2).contains(.everyone))
    }

    func testOnlyWhatAScreenOfYoursCanDraw() {
        let (_, state) = after(draft(), ["Chat and me on my screen."])
        XCTAssertEqual(roles(state, .display), [.chat])
        XCTAssertEqual(state.notice, RoomSpokenDisplays.onlyThese)
    }

    func testPlacesAndRemovingByTalking() {
        let (_, state) = after(draft(), ["Everyone and chat on my screen.", "Chat on the right, smaller."])
        XCTAssertGreaterThan(state.screens[.display]?.first { $0.known == .chat }?.rect.x ?? 0, 0.6)
        let (_, gone) = after(draft(), ["Chat and questions on my screen.", "Um, take the questions off."])
        XCTAssertEqual(roles(gone, .display), [.chat])
        let (d, none) = after(draft(), ["Chat on my screen.", "Nothing on my screen."])
        XCTAssertNil(none.screens[.display])
        XCTAssertNotEqual(room(d).uses?.second, true)
    }

    // MARK: Devices said

    func testADeviceWithAScreenIsThatScreen() {
        let start = draft([Self.dell, Self.lg], ["dell": .mine([.everyone], own: nil), "lg-tv": .audience(layout: "room")])
        let (d, state) = after(start, ["Put the chat on the Dell."])
        XCTAssertTrue(roles(state, .display).contains(.chat))
        XCTAssertEqual(state.notice, "My screen, on the Dell, has the gallery and the chat.")
        XCTAssertEqual(d.forAssistant("Put the chat on the Dell.", over: start.state()), "put the chat on my private screen")
        let (_, tv) = after(start, ["Put the chat on the LG."])
        XCTAssertTrue(roles(tv, .audience).contains(.chat))
        XCTAssertEqual(tv.notice?.hasPrefix("Audience screen, on the LG, has "), true)
    }

    func testADeviceWithNoScreenIsNotTouched() {
        for said in ["Put the chat on the Dell.", "um, chat on the Dell monitor please"] {
            let (d, state) = after(draft([Self.dell]), [said])
            XCTAssertNil(state.screens[.display], said)
            XCTAssertEqual(state.notice, RoomSpokenDisplays.notChosen("the Dell"), said)
            XCTAssertTrue(d.changes.isEmpty, "\(d.changes)")
            XCTAssertEqual(d.forAssistant(said, over: draft([Self.dell]).state()), "", said)
        }
        let (_, state) = after(draft([Self.dell]), ["The audience screen gets my slides and questions on the Dell."])
        XCTAssertTrue(roles(state, .audience).contains(.screen))
        XCTAssertFalse(roles(state, .audience).contains(.question))
    }

    func testAKnownDisplayIsGivenAnotherScreenByTalking() {
        let start = draft([Self.dell], ["dell": .mine([.chat], own: nil)])
        let (d, _) = after(start, ["Make the Dell the audience screen."])
        XCTAssertTrue(d.changes.contains(.displayRole(Self.dell.identity, .audience)), "\(d.changes)")
    }

    func testTwoAudienceDisplaysKeepOnePicture() {
        let start = draft([Self.dell, Self.lg], ["dell": .audience(layout: "room"), "lg-tv": .audience(layout: "room")])
        for said in ["chat on the Dell and questions on the LG", "something different on the LG"] {
            XCTAssertEqual(after(start, [said]).1.notice, RoomSpokenDisplays.onePicture, said)
        }
        XCTAssertTrue(roles(after(start, ["Put the chat on the Dell."]).1, .audience).contains(.chat))
    }

    // MARK: The list of participants

    func testParticipantsOnTheAudienceScreen() {
        for said in ["put the participants on the audience screen", "participant list on the projector",
                     "um, show the list of names on the audience screen"] {
            let (d, state) = after(draft(), [said])
            XCTAssertTrue(roles(state, .audience).contains(.list), "\(said): \(state.screens)")
            XCTAssertTrue(room(d).audience.layout.word.contains("live-audience"), said)
        }
        let (_, joins) = after(draft(), ["Remote participants can join, and the audience screen gets my slides."])
        XCTAssertFalse(roles(joins, .audience).contains(.list))
    }

    // MARK: The assistant

    func testStepsForYourOwnScreens() {
        var start = draft()
        start.say("something for me with the chat and questions on my screen")
        for line in ["mine chat", "mine questions", "mine2 people"] {
            guard let step = RoomBuildStep(line: line) else { return XCTFail(line) }
            start.take(step, from: 1, to: 1, words: "my screen chat questions my second screen people")
        }
        start.finished(from: 1)
        let state = start.state()
        XCTAssertEqual(roles(state, .display), [.chat, .question])
        XCTAssertEqual(roles(state, .display2), [.everyone])
        XCTAssertNil(RoomBuildStep(line: "mine code"))
        XCTAssertEqual(RoomAssistantRoom(state).lines.filter { $0.hasPrefix("mine") }.isEmpty, false)
    }

    func testAScreenNobodySpokeOfIsNotMade() {
        let step = RoomBuildStep(line: "mine chat")!
        XCTAssertFalse(step.grounded(in: "the hall gets the chat", room: RoomAssistantRoom()))
        XCTAssertTrue(step.grounded(in: "chat on my private screen", room: RoomAssistantRoom()))
        XCTAssertFalse(RoomBuildStep(line: "hall chat")!.grounded(in: "chat on my second screen", room: RoomAssistantRoom()))
    }

    // MARK: What a model may not do

    private func kept(_ lines: [String], _ said: String, _ room: RoomAssistantRoom = .init()) -> [String] {
        lines.filter { RoomBuildStep(line: $0)?.grounded(in: said, room: room) == true }
    }

    func testAStepForAScreenNobodyNamedIsDropped() {
        // As a model really answered these.
        let said = "put the gallery on my screen and the questions on my second screen"
        XCTAssertEqual(kept(["hall room", "hall off"], said), [])
        XCTAssertEqual(kept(["mine people", "mine2 questions"], said), ["mine people", "mine2 questions"])
        let bigger = "on my second screen make the chat bigger and put it on the left"
        XCTAssertEqual(kept(["mine chat left big"], bigger), [])
        XCTAssertEqual(kept(["mine2 chat left big"], bigger), ["mine2 chat left big"])
        // The audience screen that is already there is not touched either.
        let room = RoomAssistantRoom(items: [.audience: [.init(role: .screen)]])
        XCTAssertEqual(kept(["hall chat"], "chat on my screen", room), [])
        XCTAssertEqual(kept(["hall chat"], "add the chat too", room), ["hall chat"])
        XCTAssertEqual(kept(["hall chat", "mine chat"], "everyone should see the chat, and only on my own monitor also show it"),
                       ["hall chat", "mine chat"])
        XCTAssertEqual(kept(["hall chat"], "i will share my screen and they should see the chat"), ["hall chat"])
    }

    func testOnlyAnUnaskedGalleryIsDropped() {
        let said = "i want a screen for me with the list of who is here and the chat"
        XCTAssertEqual(kept(["mine people", "mine list", "mine chat"], said), ["mine list", "mine chat"])
        let watch = "everyone should see the same thing i see, and only on my own monitor also show the chat"
        XCTAssertEqual(kept(["mine people", "mine chat"], watch), ["mine chat"])
        // Every other part the model adds stands, and a gallery where nothing else is asked of that screen.
        XCTAssertEqual(kept(["hall code", "hall slides"], "the chat for the audience"), ["hall code", "hall slides"])
        XCTAssertEqual(kept(["mine people"], "slides for the audience, and a screen of my own"), ["mine people"])
        for said in ["peoples videos on my screen with the chat", "the chat on my screen, i want to see them all"] {
            XCTAssertEqual(kept(["mine people"], said), ["mine people"], said)
        }
    }

    func testAScreenTheWordsCanMeanIsNotRefused() {
        // Said of the speaker\u{2019}s own without "screen", as people did.
        for said in ["the audience sees the slides, mine shows the gallery", "slides on the big screen, a little monitor on the desk",
                     "the recording is slides, and nothing of my own besides the questions", "everybody in the hall watches, for me the chat"] {
            XCTAssertEqual(kept(["mine chat"], said), ["mine chat"], said)
        }
        XCTAssertEqual(kept(["hall chat", "video chat", "mine chat", "mine2 chat"], "add the chat too"),
                       ["hall chat", "video chat", "mine chat", "mine2 chat"])
        XCTAssertEqual(kept(["mine chat"], "the chat for the hall"), [])
    }

    func testARemovalIsReadHoweverItIsWritten() {
        for line in ["mine chat off", "mine chat removed", "mine chat remove", "mine - chat", "remove mine chat"] {
            XCTAssertEqual(RoomBuildStep(line: line), .remove(.display, .chat), line)
        }
        var draft = draft()
        draft.holding = 1
        let said = "Actually I don\u{2019}t need the chat there."
        let had = draft.say("The gallery and the chat on my screen.")
        for line in ["mine people", "mine chat"] { draft.take(RoomBuildStep(line: line)!, from: had, to: had, words: "") }
        draft.finished(from: had)
        draft.holding = draft.upcoming
        let id = draft.say(said)
        draft.take(RoomBuildStep(line: "mine chat removed")!, from: id, to: id, words: said)
        draft.finished(from: id)
        XCTAssertEqual(draft.state().screens[.display]?.compactMap(\.known), [.everyone])
    }

    func testItIsThePartJustSpokenOfOnWhicheverScreen() {
        XCTAssertEqual(RoomSpokenDisplays.pointed("for the audience remove the chat, and on my screen add it"),
                       "for the audience remove the chat, and on my screen add the chat")
        XCTAssertEqual(RoomSpokenDisplays.pointed("take the questions off the projector and put them on my monitor"),
                       "take the questions off the projector and put the questions on my monitor")
        for kept in ["slides and chat, put it on the left", "take the chat off, no, put it back",
                     "add the chat and show that logo"] {
            XCTAssertEqual(RoomSpokenDisplays.pointed(kept), kept)
        }
        var draft = draft()
        draft.holding = 1
        draft.say("For the audience remove the chat, and on my screen add it.")
        XCTAssertEqual(draft.state().screens[.display]?.compactMap(\.known), [.chat])
    }

    func testOneQuestionAndTheListOfThemHaveTheirOwnWords() {
        let ready = RoomLiveMoves.arranged([.screen, .question], id: "audience")
        let own = RoomLiveMoves.arranged([.screen, .question], id: "live-audience")
        XCTAssertEqual(RoomSpokenDraft.partTitle(.question, on: .display, among: []), "Questions")
        XCTAssertEqual(RoomSpokenDraft.partTitle(.question, on: .audience, among: ready), "Questions")
        XCTAssertEqual(RoomSpokenDraft.partTitle(.question, on: .audience, among: own), "Question")
        XCTAssertEqual(RoomSpokenDraft.partTitle(.question, on: .recording, among: []), "Question")
        XCTAssertTrue(RoomSpokenDraft.caption(.recording, parts: own, all: [:]).lowercased().hasSuffix("question"))
    }

    func testWithNothingLeftTheWordsStand() {
        let said = "Put the gallery on my screen."
        var draft = draft()
        draft.holding = 1
        draft.say(said)
        for step in ["hall room", "hall off"].compactMap(RoomBuildStep.init(line:))
        where step.grounded(in: said, room: .init()) { draft.take(step, from: 1, to: 1, words: said) }
        draft.finished(from: 1)
        draft.holding = nil
        XCTAssertEqual(roles(draft.state(), .display), [.everyone])
        XCTAssertNil(draft.state().screens[.audience])
    }

    func testASecondScreenBeforeAnyIsSentAsMyScreen() {
        XCTAssertEqual(draft().forAssistant("A second screen for me with chat.", over: draft().state()),
                       "my private screen for me with chat")
    }

    func testAsItIsDrawn() {
        let (_, state) = after(draft(), ["Chat on my screen.", "The questions and the gallery on my second screen."])
        let drawn = RoomSpokenDraft.asDrawn(state.screens, state.now.room.setup)
        XCTAssertEqual(drawn[.display]?.first?.rect.w ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(drawn[.display2], state.screens[.display2])
        XCTAssertEqual(RoomSpokenDraft.caption(.display2, parts: state.screens[.display2] ?? [], all: state.screens),
                       "Gallery and questions")
    }

    func testWhatTheSentencesFound() {
        let (d, state) = after(draft(), ["Swap my two screens."])
        XCTAssertNil(state.screens[.display])
        XCTAssertTrue(d.changes.isEmpty)
        let (_, named) = after(draft(), ["Call my second screen the chat screen."])
        XCTAssertEqual(named.titles[.display], "Chat screen")
        for said in ["in the hall show my slides and on my screen the gallery and the chat",
                     "record my slides with me in the corner, and give me the chat on my screen"] {
            XCTAssertFalse(roles(after(draft(), [said]).1, .display).contains(.screen), said)
        }
        XCTAssertEqual(roles(after(draft(), ["Just for me, the questions."]).1, .display), [.question])
        XCTAssertEqual(draft().forAssistant("on my other screen show who is talking", over: draft().state()),
                       "on my private screen show who is talking")
        XCTAssertEqual(RoomBuildStep(line: "hall people")?.meant(in: "the audience screen gets the participants"),
                       RoomBuildStep(line: "hall list"))
    }

    // MARK: Half said, taken back and kept

    func testHalfSentencesAndUndo() {
        var half = draft()
        for partial in ["chat", "chat on", "chat on my", "chat on my screen"] {
            half.partial = partial
            _ = half.state()
        }
        XCTAssertEqual(roles(half.state(), .display), [.chat])
        let (d, state) = after(draft(), ["Chat on my screen.", "Undo that."])
        XCTAssertNil(state.screens[.display])
        XCTAssertTrue(d.changes.isEmpty)
    }

    func testWhatIsMadeIsThatScreensOwnLayout() throws {
        let (d, _) = after(draft(), ["Chat and everyone on my screen.", "Chat on the left."])
        let setup = room(d)
        let mine = try XCTUnwrap(setup.myScreens.first)
        XCTAssertEqual(Set(mine.pieces), [.chat, .everyone])
        let layout = try XCTUnwrap(setup.ownLayouts.first { $0.id == mine.own })
        // And it is what the page starts from next time.
        var kept = d.base
        kept.setup = setup
        let again = RoomSpokenDraft(base: kept, facts: d.facts, editing: true)
        XCTAssertEqual(again.state().screens[.display], layout.parts)
    }

    func testTheNewChangesReadBack() throws {
        let changes: [RoomChange] = [.myScreens([RoomMyScreen(id: "mine", name: "Chat screen")]),
                                     .displayRole(Self.dell.identity, .mine("mine"))]
        let read = RoomChange.read(try JSONEncoder().encode(changes))
        XCTAssertEqual(read.changes, changes)
        XCTAssertEqual(read.refused, [])
    }
}
