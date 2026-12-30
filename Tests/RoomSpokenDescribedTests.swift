import XCTest

/// What the old "Describe it" page read from a sentence, which the live page's words must read too.
@MainActor
final class RoomSpokenDescribedTests: XCTestCase {
    private func say(_ sentences: String...) -> RoomSpokenDraft {
        var draft = RoomSpokenDraft()
        for sentence in sentences { draft.say(sentence) }
        return draft
    }

    func testAFullDescriptionInOneBreath() {
        let draft = say("record the screen and the speaker, share my screen when the room opens, no questions, show the chat on the projector")
        XCTAssertTrue(draft.changes.contains(.shareOnOpen(true)), "\(draft.changes)")
        XCTAssertTrue(draft.changes.contains(.questions(false)), "\(draft.changes)")
        XCTAssertNotNil(draft.state().screens[.recording])
        XCTAssertEqual(draft.state().screens[.audience]?.contains { $0.known == .chat }, true)
    }

    func testTheLaterWordsStand() {
        let draft = say("countdown of 5 seconds before recording", "countdown of 3 seconds before recording")
        XCTAssertEqual(draft.changes.filter { $0.kind == .countdown }, [.countdown(3)])
    }

    func testARefusalIsARefusal() {
        XCTAssertTrue(say("don't share my screen when the room opens").changes.contains(.shareOnOpen(false)))
        XCTAssertNotEqual(say("Please don\u{2019}t start recording on its own.").state().now.room.recordOnOpen, true)
        XCTAssertEqual(say("Nobody joins from home, it is all of them in the room.").state().now.room.remotePeople, .nobody)
    }

    func testOthersElsewhereAreLetIn() {
        XCTAssertTrue(say("half the class is at home").changes.contains(.guests(true)))
    }

    func testTheRoomIsNamed() {
        XCTAssertEqual(say("call this room Tuesday Circle").state().now.room.name, "Tuesday Circle")
    }

    func testWhatCanBeDoneIsDoneBesideWhatCannot() {
        let draft = say("add subtitles and blur my background")
        XCTAssertTrue(draft.changes.contains(.background("blur")), "\(draft.changes)")
    }

    func testEveryoneSideBySideIsEveryone() {
        let draft = say("everyone side by side in the recording")
        XCTAssertEqual(draft.state().screens[.recording]?.contains { $0.known == .everyone }, true)
    }

    func testAWholeDictatedDescription() {
        let draft = say("I want a room in which I open and one is my audience screen where I show my screen share, my chat, "
            + "and a cutout of my own face, my camera view. So actually, this is for the recording. The screen share, the chat, "
            + "and my face is for the recording, and the audience screen should be the same as that but without the cutout of "
            + "my camera because they're going to be in front of me either way. So yeah, that's what I want. Questions can "
            + "stay off. I think that's it")
        let screens = draft.state().screens
        XCTAssertEqual(Set((screens[.recording] ?? []).compactMap(\.known)), [.screen, .chat, .me])
        XCTAssertEqual(Set((screens[.audience] ?? []).compactMap(\.known)), [.screen, .chat])
        XCTAssertTrue(draft.changes.contains(.questions(false)), "\(draft.changes)")
    }

    func testAnUnrelatedRemarkChangesNothing() {
        XCTAssertEqual(say("what's the weather like today").changes, [])
    }

    func testTheSwitchesHaveTheSettingsNames() {
        XCTAssertEqual(RoomChangeWords.title(.shareOnOpen), "Share my screen when it opens")
        XCTAssertEqual(RoomChangeWords.title(.secondPiece), RoomSetupPart.second.title)
    }

    func testALineUnderASwitchThatIsOffSaysOnlyWhatIsSo() {
        XCTAssertEqual(RoomSetupRules.switchLine(isOn: true, on: "Comes on"), "Comes on")
        XCTAssertNil(RoomSetupRules.switchLine(isOn: false, on: "Comes on"))
        XCTAssertEqual(RoomSetupRules.switchLine(isOn: false, on: nil, off: "As now"), "As now")
        var setup = RoomSetup()
        XCTAssertEqual(RoomSetupRules.offLine(setup), RoomSetupRules.asks)
        setup.uses = RoomScreenUses()
        XCTAssertNil(RoomSetupRules.offLine(setup), "told no: nothing to say")
    }

    // MARK: Names, who may come, and what is not yet decided

    func testARoomIsNamedByWhatItIsForAndByWhatTheyCallIt() {
        XCTAssertEqual(say("this is for my physics lesson, no questions").state().now.room.name, "Physics lesson")
        XCTAssertEqual(say("it\u{2019}s our Friday demo").state().now.room.name, "Friday demo")
        XCTAssertEqual(say("this is for my physics lesson", "call it Tuesday Circle").state().now.room.name, "Tuesday Circle")
        XCTAssertEqual(say("call it Tuesday Circle", "this is for my physics lesson").state().now.room.name, "Tuesday Circle")
        XCTAssertEqual(say("call it Circle", "call it Square").state().now.room.name, "Square")
        for who in ["it is for the students in my class", "the audience screen is for the whole class", "it is for my class",
                    "people join for the meeting"] {
            XCTAssertEqual(say(who).state().now.room.name, "New room", who)
        }
        XCTAssertTrue(say("this is for my physics lesson").changes.contains(.name("Physics lesson")))
    }

    func testPeopleJoiningPutsNobodyOnAPicture() {
        let draft = say("Record my screen and chat.", "People can join from elsewhere.")
        XCTAssertEqual(draft.state().screens[.recording]?.contains { $0.known == .everyone }, false)
        XCTAssertTrue(draft.changes.contains(.guests(true)), "\(draft.changes)")
    }

    func testWhatTheNextWordCanTurnIsNotActedOn() {
        for (heard, firm) in [("Questions can stay", ""), ("I want no", ""), ("Share my screen. Questions", "Share my screen."),
                              ("put the chat on the left, don\u{2019}t", "put the chat on the left,"),
                              ("Questions can stay off", "Questions can stay off"), ("call it Tues", "")] {
            XCTAssertEqual(RoomSpokenDraft.firm(heard), firm, heard)
        }
        var draft = RoomSpokenDraft()
        draft.partial = "Questions can stay"
        XCTAssertFalse(draft.state().now.said.contains(.questions))
    }

    func testOnlyAPlainSayingIsNotWaitedFor() {
        XCTAssertEqual(RoomSpokenDraft.plainParts("the audience screen shows my screen share and the chat on the right")?.roles, [.screen, .chat])
        XCTAssertNotNil(RoomSpokenDraft.plainParts("The recording is for my screen, the chat on the left and a cutout of my own face in the corner."))
        for unsure in ["the audience screen shows my screen and the chat", "the recording is the same as the audience screen",
                       "no chat on the right of the recording", "put the chat on the right"] {
            XCTAssertNil(RoomSpokenDraft.plainParts(unsure), unsure)
        }
    }

    func testTheLaptopPromisesOnlyWhatIsThere() {
        let both = say("There is an audience screen.", "A presenter brings their own laptop.")
        let line = { (draft: RoomSpokenDraft) in RoomSpokenDraft.caption(.laptop, parts: [], all: draft.state().screens) }
        XCTAssertEqual(line(both), "The audience screen goes on it")
        let gone = say("There is an audience screen.", "A presenter brings their own laptop.", "No audience screen.")
        XCTAssertEqual(line(gone), "For their slides")
    }
}
