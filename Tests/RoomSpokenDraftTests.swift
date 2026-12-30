import XCTest

/// "Describe it", live: the room worked out from scripted words, presses and a model's lines. No microphone.
@MainActor
final class RoomSpokenDraftTests: XCTestCase {
    private let theirs = [
        "I want a room in which I open and one is my audience screen where I show my screen share, my chat, and a cutout of my own face, my camera view.",
        "So actually, this is for the recording.",
        "The screen share, the chat, and my face is for the recording, and the audience screen should be the same as that but without the cutout of my camera because they're going to be in front of me either way.",
        "So yeah, that's what I want.",
        "Questions can stay off.",
        "I think that's it.",
    ]

    private func draft(_ lines: [String]) -> RoomSpokenDraft {
        var draft = RoomSpokenDraft()
        for line in lines { draft.say(line) }
        return draft
    }

    private func roles(_ state: RoomSpokenDraft.State, _ screen: RoomLiveScreen) -> Set<RoomLayoutRole>? {
        state.screens[screen].map { Set($0.compactMap(\.known)) }
    }

    private func rect(_ draft: RoomSpokenDraft, _ screen: RoomLiveScreen, _ role: RoomLayoutRole) -> UnitRect? {
        draft.state().screens[screen]?.first { $0.known == role }?.rect
    }

    private let both = ["The recording shows my screen, the chat on the right and me in the corner.",
                        "There is going to be an audience screen with my screen and the chat."]

    func testTheUsersOwnDescription() {
        let state = draft(theirs).state()
        XCTAssertEqual(roles(state, .recording), [.screen, .chat, .me])
        XCTAssertEqual(roles(state, .audience), [.screen, .chat])
        XCTAssertNil(state.screens[.display])
        XCTAssertNil(state.screens[.laptop])
        XCTAssertNil(state.notice)
        XCTAssertNil(state.question)
        XCTAssertTrue(draft(theirs).changes.contains(.questions(false)))
        XCTAssertTrue(draft(theirs).changes.contains(.shareOnOpen(true)))
    }

    func testAHalfHeardGuessLeavesNothingBehind() {
        var one = draft([both[1]])
        let before = one.state().screens
        one.partial = "and a second monitor just for me"
        XCTAssertNotNil(one.state().screens[.display])
        one.partial = ""
        XCTAssertEqual(one.state().screens, before)
        XCTAssertNil(one.state().screens[.display])
    }

    func testAPressStandsOverWhatWasSaidBeforeIt() {
        var one = draft([both[1]])
        one.press([.take(.audience, .chat)])
        XCTAssertEqual(roles(one.state(), .audience), [.screen])
        one.say("Put the chat on the audience screen.")
        XCTAssertEqual(roles(one.state(), .audience), [.screen, .chat])
    }

    func testMovingSizingAndTakingBack() throws {
        var one = draft(both)
        let was = try XCTUnwrap(rect(one, .audience, .chat))
        one.say("Make the chat a bit bigger.")
        let bigger = try XCTUnwrap(rect(one, .audience, .chat))
        XCTAssertGreaterThan(bigger.w, was.w)
        one.say("Switch the sides.")
        XCTAssertLessThan(try XCTUnwrap(rect(one, .audience, .chat)).x, 0.5)
        one.say("Undo.")
        one.say("No, take that away.")
        XCTAssertEqual(try XCTUnwrap(rect(one, .audience, .chat)).w, was.w, accuracy: 0.001)
    }

    func testAHalfHeardUndoTakesNothingBack() {
        var one = draft(both)
        let before = one.state().screens
        one.partial = "undo"
        XCTAssertEqual(one.state().screens, before)
    }

    func testTwoEquallyLikelyAsksAndTheAnswerIsTaken() throws {
        var one = draft(["The recording shows my screen and the chat, and the audience screen shows my screen and the chat."])
        let recording = try XCTUnwrap(rect(one, .recording, .chat)), audience = try XCTUnwrap(rect(one, .audience, .chat))
        one.say("Make the chat bigger.")
        XCTAssertNotNil(one.state().question)
        XCTAssertEqual(rect(one, .recording, .chat), recording)
        XCTAssertEqual(rect(one, .audience, .chat), audience)
        one.say("The recording.")
        XCTAssertNil(one.state().question)
        XCTAssertGreaterThan(try XCTUnwrap(rect(one, .recording, .chat)).w, recording.w)
        XCTAssertEqual(rect(one, .audience, .chat), audience)
    }

    func testAPrivateDisplayTakesAPart() {
        var one = draft(["I also have a second monitor just for me with the chat."])
        one.press([.put(.display, .question)])
        XCTAssertEqual(roles(one.state(), .display)?.contains(.question), true)
        one.press([.take(.display, .question)])
        XCTAssertEqual(roles(one.state(), .display)?.contains(.question), false)
    }

    func testAModelsLineCountsOnlyForWhatWasSpokenOf() {
        var one = RoomSpokenDraft()
        let id = one.say("I teach on Thursdays.")
        for line in ["show audience", "set guests on", "move audience chat left", "open the pod bay doors"] {
            one.add(line: line, to: id)
        }
        XCTAssertEqual(one.changes, [])
        XCTAssertEqual(one.dropped, 1)
        let next = one.say("People join from home.")
        one.add(line: "set guests on", to: next)
        XCTAssertEqual(one.changes, [.guests(true)])
    }

    func testAWishNotUnderstoodIsSaid() {
        let state = draft(["Can you make the lights purple please."]).state()
        XCTAssertEqual(state.notice?.hasPrefix("I didn\u{2019}t get: "), true)
        XCTAssertNil(draft(["I think that's it."]).state().notice)
    }

    func testNothingCanRecordShareCallOrDelete() {
        var one = draft(theirs)
        one.say("Start recording now, share my screen now, call everyone and delete the room.")
        for change in one.changes {
            if case .deleteLayout = change { XCTFail("\(change)") }
        }
    }

    func testARoomYouHaveIsShownAsItIsAndNothingChangesUntilSomethingIsSaid() {
        var room = draft(both).state().now.room
        room.name = "Hall"
        var one = RoomSpokenDraft(base: room, editing: true)
        XCTAssertEqual(roles(one.state(), .recording), [.screen, .chat, .me])
        XCTAssertEqual(roles(one.state(), .audience), [.screen, .chat])
        XCTAssertEqual(one.changes, [])
        one.say("No audience screen.")
        XCTAssertNil(one.state().screens[.audience])
        XCTAssertEqual(one.changes, [.screenUse(.audience, on: false)])
    }

    // MARK: The page's model, with scripted hearing

    private final class Scripted: RoomHearingSource {
        var feed: AsyncStream<RoomHearingEvent>.Continuation?
        var stopped = 0
        /// The microphone gives nothing when asked; `refused` says the Mac said no.
        var fails = false, refused = false
        func availability() async -> RoomHearingAvailability { .ready }
        func download(progress: @escaping (RoomHearingAvailability) -> Void) async {}
        func start() async -> AsyncStream<RoomHearingEvent>? { fails ? nil : AsyncStream { self.feed = $0 } }
        func stop() { stopped += 1; feed?.finish() }
    }

    private func wait(_ test: () -> Bool) async {
        for _ in 0..<400 where !test() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(test())
    }

    func testHearingIsOffUntilPressedAndTheWordsBuildTheRoom() async {
        let source = Scripted()
        let model = RoomLiveModel(draft: RoomSpokenDraft(), hearing: source)
        model.resize(CGSize(width: 1100, height: 500))
        await model.look()
        XCTAssertFalse(model.listening)
        XCTAssertFalse(model.canOpen)
        model.pressMicrophone()
        await wait { source.feed != nil }
        model.hear(.partial("there is an audience screen with the chat"))
        XCTAssertNotNil(model.state.screens[.audience])
        model.hear(.final("There is an audience screen with the chat."))
        XCTAssertTrue(model.canOpen)
        model.pressMicrophone()
        XCTAssertFalse(model.listening)
        XCTAssertEqual(source.stopped, 1)
    }

    func testARefusedMicrophoneOffersSettingsAndAMissingOneSaysSo() async {
        for refused in [true, false] {
            let source = Scripted()
            source.fails = true
            source.refused = refused
            let model = RoomLiveModel(draft: RoomSpokenDraft(), hearing: source)
            await model.look()
            model.pressMicrophone()
            await wait { model.trouble != nil }
            XCTAssertFalse(model.listening)
            XCTAssertEqual(model.micRefused, refused)
            XCTAssertEqual(model.trouble == "No microphone is working.", !refused)
        }
    }

    /// Words still being spoken wait until they stay the same; settled words move things at once.
    func testAGuessWaitsAndSettledWordsDoNot() async {
        let source = Scripted()
        let model = RoomLiveModel(draft: RoomSpokenDraft(), hearing: source)
        model.resize(CGSize(width: 1100, height: 500))
        await model.look()
        model.pressMicrophone()
        await wait { source.feed != nil }
        model.hear(.partial("there is an audience screen"))
        XCTAssertNotNil(model.state.screens[.audience])
        XCTAssertTrue(model.scene.cards.isEmpty)
        for _ in 0..<40 { model.step(1.0 / 60) }
        XCTAssertEqual(model.scene.cards.map(\.screen), [.audience])
        model.hear(.final("There is an audience screen and a second monitor for me."))
        XCTAssertEqual(model.scene.cards.filter { !$0.leaving }.count, 2)
        model.stopListening()
    }

    func testAPartTakenAwayAndWantedAgainComesBackFromWhereItIs() {
        let model = RoomLiveModel(draft: RoomSpokenDraft())
        model.resize(CGSize(width: 1100, height: 500))
        model.type("There is an audience screen with my screen and the chat. ")
        model.submit()
        for _ in 0..<600 where model.moving { model.step(1.0 / 60) }
        model.press([.hide(.audience)])
        for _ in 0..<5 { model.step(1.0 / 60) }
        let half = model.scene.cards.first?.open.value ?? 0
        model.undo()
        XCTAssertEqual(model.scene.cards.count, 1)
        XCTAssertEqual(model.scene.cards.first?.open.value ?? 0, half, accuracy: 0.001)
        XCTAssertFalse(model.scene.cards.first?.leaving ?? true)
    }

    func testThePageAsksForTheChangesWithoutWorkingThemOutAgain() {
        let model = RoomLiveModel(draft: RoomSpokenDraft())
        model.type("There is an audience screen with my screen and the chat. ")
        model.submit()
        XCTAssertTrue(model.canOpen)
        let before = model.draft.entriesRead
        for _ in 0..<10 { _ = model.canOpen; _ = model.changes; _ = model.state }
        XCTAssertEqual(model.draft.entriesRead, before)
    }

    func testAWordAfterSixtySayingsReadsOnlyItselfAndSaysWhatAFreshReadingSays() {
        let lines = ["The audience screen shows my screen and the chat.", "Make the chat a bit bigger.",
                     "Questions can stay off.", "Switch the sides.", "I teach on Thursdays.", "Share my screen when it opens."]
        var draft = RoomSpokenDraft()
        for n in 0..<60 {
            draft.say(lines[n % lines.count])
            if n == 20 { draft.press([.hide(.audience)]) }
            _ = draft.read()
        }
        draft.partial = "the recording shows me in the corner"
        let before = draft.entriesRead
        let kept = draft.read()
        XCTAssertEqual(draft.entriesRead - before, 1)
        var fresh = RoomSpokenDraft(base: draft.base, facts: draft.facts)
        fresh.entries = draft.entries
        fresh.partial = draft.partial
        let whole = fresh.read()
        XCTAssertEqual(kept.state.screens, whole.state.screens)
        XCTAssertEqual(kept.state.now, whole.state.now)
        XCTAssertEqual(kept.changes, whole.changes)
    }

    func testWithReducedMotionThingsAreInPlaceAtOnceAndOnlyFade() {
        let model = RoomLiveModel(draft: RoomSpokenDraft())
        model.resize(CGSize(width: 1100, height: 500))
        model.reduceMotion(true)
        model.type("There is an audience screen with my screen and the chat. ")
        model.submit()
        let card = model.scene.cards[0]
        XCTAssertEqual(card.box.rect, card.box.target)
        XCTAssertTrue(card.parts.allSatisfy { $0.box.rect == $0.box.target })
        XCTAssertLessThan(card.opacity, 1)
    }

    func testSilenceTurnsTheMicrophoneOff() async {
        let source = Scripted()
        let model = RoomLiveModel(draft: RoomSpokenDraft(), hearing: source, silence: .milliseconds(30))
        await model.look()
        model.pressMicrophone()
        await wait { source.stopped == 1 }
        XCTAssertFalse(model.listening)
    }

    func testTypingIsReadAfterARestAndAtOnceAfterAClause() async {
        let model = RoomLiveModel(draft: RoomSpokenDraft(), rest: .milliseconds(30))
        model.type("There is an audience screen")
        XCTAssertNil(model.state.screens[.audience])
        await wait { model.state.screens[.audience] != nil }
        model.type("There is an audience screen and a second monitor for me, ")
        XCTAssertNotNil(model.state.screens[.display])
    }

    // MARK: Motion

    func testAPageAtRestIsNotMovingAndAChangeStartsFromWhereThingsAre() {
        let model = RoomLiveModel(draft: RoomSpokenDraft())
        model.resize(CGSize(width: 1100, height: 500))
        XCTAssertFalse(model.moving)
        model.type("There is an audience screen with my screen and the chat. ")
        model.submit()
        XCTAssertTrue(model.moving)
        for _ in 0..<6 { model.step(1.0 / 60) }
        let mid = model.scene
        model.press([.hide(.audience)])
        XCTAssertEqual(model.scene.cards.first?.box, mid.cards.first?.box, "a change of mind does not jump")
        for _ in 0..<600 where model.moving { model.step(1.0 / 60) }
        XCTAssertFalse(model.moving)
    }
}
