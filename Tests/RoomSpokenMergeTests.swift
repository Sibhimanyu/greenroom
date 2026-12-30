//
//  RoomSpokenMergeTests.swift
//
//  Where an assistant\u{2019}s answer writes a screen, that is the screen (`RoomSpokenMerge`), and nothing moves
//  when it says what was already drawn.
//

import XCTest

final class RoomSpokenMergeTests: XCTestCase {
    private func merged(_ before: RoomSpokenMerge.Screens, _ guess: RoomSpokenMerge.Screens, _ lines: [String], _ said: String,
                        certain: [RoomLiveScreen: Set<RoomLayoutRole>] = [:]) -> RoomSpokenMerge.Screens {
        RoomSpokenMerge.screens(before: before, guess: guess, lines: lines.compactMap(RoomBuildStep.init(line:)),
                                sentence: said, certain: certain)
    }

    private func set(_ screens: RoomSpokenMerge.Screens) -> [RoomLiveScreen: Set<RoomLayoutRole>] { screens.mapValues(Set.init) }

    func testTheStartingPairGoesWhenTheAnswerWritesTheScreen() {
        let out = merged([:], [.display: [.everyone, .chat]], ["mine list"], "i need to see who has joined on my screen")
        XCTAssertEqual(set(out), [.display: [.list]])
    }

    func testAScreenNothingIsWrittenOnIsLeftAlone() {
        XCTAssertEqual(merged([:], [.display: [.everyone, .chat]], ["hall slides"], "my screen, and slides for the audience")[.display], nil)
        XCTAssertEqual(merged([:], [.display: [.everyone, .chat]], [], "a screen for me"), [:])
    }

    func testWhatItHadAndIsNotSpokenOfStays() {
        let had: RoomSpokenMerge.Screens = [.display: [.everyone, .chat]]
        let added = merged(had, [.display: [.everyone, .chat, .question]], ["mine questions"], "add the questions to my screen")
        XCTAssertEqual(set(added), [.display: [.everyone, .chat, .question]])
        // Spoken of and left out, or "only", or removed by the words.
        XCTAssertEqual(set(merged(had, had, ["mine people"], "take the chat off my screen")), [.display: [.everyone]])
        XCTAssertEqual(set(merged(had, had, ["mine list"], "only the list on my screen")), [.display: [.list]])
        XCTAssertEqual(set(merged(had, [.display: [.chat]], ["mine chat"], "lose the faces")), [.display: [.chat]])
    }

    func testWhatWasSaidPlainlyStays() {
        let out = merged([:], [.audience: [.screen, .chat]], ["hall slides"], "slides on the audience screen, chat on the right",
                         certain: [.audience: [.screen, .chat]])
        XCTAssertEqual(set(out), [.audience: [.screen, .chat]])
    }

    func testRemovesAndCopies() {
        let had: RoomSpokenMerge.Screens = [.audience: [.screen, .chat]]
        XCTAssertEqual(set(merged(had, had, ["hall chat off", "hall slides"], "no chat in the hall")), [.audience: [.screen]])
        XCTAssertEqual(merged(had, had, ["hall chat off"], "no chat in the hall"), [:])
        XCTAssertEqual(set(merged(had, [.audience: [.screen, .chat], .display: [.everyone, .chat]], ["mine = hall"],
                                  "the same on my screen")), [.display: [.screen, .chat]])
    }

    // MARK: In the draft

    private func answered(_ said: String, _ lines: [String]) -> (before: RoomSpokenDraft.State, after: RoomSpokenDraft.State) {
        var draft = RoomSpokenDraft()
        draft.holding = 1
        let id = draft.say(said)
        let before = draft.state()
        for step in lines.compactMap(RoomBuildStep.init(line:)) { draft.take(step, from: id, to: id, words: said) }
        draft.finished(from: id)
        return (before, draft.state())
    }

    func testNothingMovesWhenTheAnswerIsTheFirstGuess() {
        let (before, after) = answered("Put the gallery and the chat on my screen.", ["mine people", "mine chat"])
        XCTAssertFalse((before.screens[.display] ?? []).isEmpty)
        XCTAssertEqual(before.screens, after.screens)
    }

    func testTheAnswerIsTheScreen() {
        let (_, after) = answered("I need to see who has joined, by name, on my screen.", ["mine list"])
        XCTAssertEqual(after.screens[.display]?.compactMap(\.known), [.list])
    }

    func testALineForAScreenTheSentenceNamesIsNeverLost() {
        let said = "The video file should have my slides and my face, my screen only the chat."
        let (_, after) = answered(said, ["video slides fill", "video me", "mine chat"].filter {
            RoomBuildStep(line: $0)?.grounded(in: said, room: .init()) == true
        })
        XCTAssertEqual(after.screens[.display]?.compactMap(\.known), [.chat])
        for said in ["give me a screen with the faces", "the hall watches my slides while i keep an eye on the questions"] {
            let line = said.contains("faces") ? "mine people" : "mine questions"
            XCTAssertEqual(RoomBuildStep(line: line)?.grounded(in: said, room: .init()), true, said)
        }
    }

    // MARK: The second reading

    private func twice(_ said: String, _ first: [String], _ second: [String], had: [String] = [])
        -> (first: [RoomLiveScreen: [RoomLayoutPart]], both: [RoomLiveScreen: [RoomLayoutPart]]) {
        var draft = RoomSpokenDraft()
        if !had.isEmpty {
            draft.holding = 1
            let id = draft.say("")
            let earlier = draft.say("As it was.")
            for step in had.compactMap(RoomBuildStep.init(line:)) { draft.take(step, from: earlier, to: earlier, words: "") }
            draft.finished(from: earlier)
            _ = id
        }
        draft.holding = draft.upcoming
        let id = draft.say(said)
        for step in first.compactMap(RoomBuildStep.init(line:)) { draft.take(step, from: id, to: id, words: said) }
        draft.finished(from: id)
        let one = draft.state().screens
        draft.checked(second.compactMap(RoomBuildStep.init(line:)), from: id, to: id, words: said)
        return (one, draft.state().screens)
    }

    func testAgreeingReadingsMoveNothing() {
        let lines = ["hall slides", "hall chat right small", "mine people", "mine chat"]
        let out = twice("Slides and chat for the audience, and the gallery and chat on my screen.", lines,
                        ["hall slides", "hall chat", "mine people", "mine chat"])
        XCTAssertEqual(out.first, out.both)
    }

    func testWhereTheyDisagreeTheSecondStandsAndTheRestStaysPut() {
        let out = twice("Slides for the audience, and something to read on my screen.",
                        ["hall slides", "mine chat"], ["hall slides", "mine questions"])
        XCTAssertEqual(out.both[.audience], out.first[.audience])
        XCTAssertEqual(out.both[.display]?.compactMap(\.known), [.question])
    }

    func testAScreenThatWasThereBeforeIsNotHiddenByTheSecondReading() {
        let out = twice("Add the chat to my screen.", ["mine chat"], ["mine chat"], had: ["hall slides", "mine people"])
        XCTAssertNotNil(out.both[.audience])
        XCTAssertEqual(out.first, out.both)
    }

    func testASecondScreenOfYoursOnlyTheFirstReadingMadeGoes() {
        let out = twice("I want to read the chat on my screen.", ["mine chat", "mine2 people"], ["mine chat"])
        XCTAssertNotNil(out.first[.display2])
        XCTAssertNil(out.both[.display2])
        XCTAssertEqual(out.both[.display], out.first[.display])
    }

    func testASecondScreenOfYoursThatWasThereStays() {
        let out = twice("Put the chat on my screen.", ["mine chat"], ["mine chat"], had: ["mine people", "mine2 questions"])
        XCTAssertNotNil(out.both[.display2])
    }

    func testParticipantsAreTheList() {
        XCTAssertEqual(RoomBuildStep(line: "mine participants")?.spot?.role, .list)
    }
}
