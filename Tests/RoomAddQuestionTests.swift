import XCTest

/// "Add a question" (day 29): the box, the press, and that a team's question with no name is named nowhere others look.
@MainActor final class RoomAddQuestionTests: XCTestCase {

    private func question(_ name: String = "", author: String = "", addedBy: String = "", team: String = "",
                          addedByID: String = "", status: QuestionStatus = .new) -> AudienceQuestion {
        var q = AudienceQuestion(id: "1", text: "Where do the clips go?", name: name, votes: 0, status: status, created: "1")
        (q.author, q.addedBy, q.team, q.addedByID) = (author, addedBy, team, addedByID)
        return q
    }

    func testTheBoxSaysHowMuchIsLeftOnlyNearTheLimit() {
        XCTAssertNil(RoomAskBoxRules.left(String(repeating: "a", count: 239)))
        XCTAssertEqual(RoomAskBoxRules.left(String(repeating: "a", count: 240)), 40)
        XCTAssertEqual(RoomAskBoxRules.left(String(repeating: "a", count: 281)), -1)
        XCTAssertEqual(RoomAskBoxRules.longest, QuestionsRules.maxQuestionLength, "the audience page\u{2019}s limit")
        XCTAssertFalse(RoomAskBoxRules.canSend("  \n ", busy: false))
        XCTAssertFalse(RoomAskBoxRules.canSend("why", busy: true))
        XCTAssertFalse(RoomAskBoxRules.canSend(String(repeating: "a", count: 281), busy: false))
        XCTAssertTrue(RoomAskBoxRules.canSend("why", busy: false))
    }

    func testWhoIsNamedWhere() {
        let host = question(author: "Host"), helper = question(addedBy: "Priya \u{00B7} Moderator")
        let phone = question(), named = question("Ravi", addedBy: "Priya \u{00B7} Operator")
        XCTAssertEqual([host, helper, phone].map(RoomTeamQuestionRules.addedBy), ["you", "Priya", nil])
        XCTAssertEqual([host, helper, phone, named].map(RoomTeamQuestionRules.asker), ["", "", "someone", "Ravi"])
        XCTAssertEqual([host, helper, phone, named].map(RoomTeamQuestionRules.noAskerLine), [true, true, false, false])
        // After the Mac starts again the service still says whose it was.
        XCTAssertEqual(RoomTeamQuestionRules.addedBy(question(team: "host")), "you")
        XCTAssertEqual(RoomTeamQuestionRules.addedBy(question(team: "crew")), "a helper")
    }

    func testThePanelTellsTheTeamAndAScreenNeverDoes() {
        let line = RoomQuestionLine(id: "1", text: "q", asker: "", votes: 0, addedBy: "Priya")
        // No votes, no words about votes (30 Dec).
        XCTAssertEqual(line.teamLine, "Added by Priya")
        XCTAssertEqual(line.askerAndVotes, "", "the audience screen\u{2019}s list")
        XCTAssertEqual(line.byline, "")
        XCTAssertEqual(RoomQuestionLine(id: "3", text: "q", asker: "Ravi", votes: 0).byline, "Asked by Ravi")
        let named = RoomQuestionLine(id: "2", text: "q", asker: "Ravi", votes: 1, addedBy: "you")
        XCTAssertEqual(named.teamLine, "Ravi, 1 vote")
        XCTAssertEqual(named.byline, "Asked by Ravi, 1 vote")
    }

    func testAListingSaysWhoseItWas() throws {
        let data = Data(#"{"open":true,"questions":[{"id":"1","text":"a","name":"","team":"crew","author":{"id":"c1","name":"Priya","role":"moderator"}},{"id":"2","text":"b","name":""}]}"#.utf8)
        let list = try XCTUnwrap(QuestionsRules.decodeListing(data)).questions
        XCTAssertEqual([list[0].team, list[0].addedByID, list[1].team, list[1].addedByID], ["crew", "c1", "", ""])
        XCTAssertEqual(QuestionsRules.hostDeviceId("AB"), "host-ab", "as ever outside a room")
        XCTAssertEqual(QuestionsRules.hostDeviceId("AB", room: true), "room-host-ab")
    }

    func testTheRecordingNamesTheAskerAlone() {
        let seeded = QuestionLogRules.seed([question(author: "Host", status: .shown)])
        XCTAssertEqual(seeded.first?.by, "Host", "outside a room, as ever")
        let room = RoomTeamQuestionRules.unsigned(seeded, room: true)
        XCTAssertEqual(RoomTeamQuestionRules.unsigned(seeded, room: false), seeded)
        let track = QuestionTrack.read(room, takeEnd: 10)
        XCTAssertEqual(track.visible.map(QuestionWords.asker), [""], "the recording, the Watch page and its chapters")
        XCTAssertEqual(QuestionWords.line(track.visible[0]), "Where do the clips go?")
        let named = RoomTeamQuestionRules.unsigned(QuestionLogRules.seed([question("Ravi", addedBy: "Priya")]), room: true)
        XCTAssertEqual(QuestionTrack.read(named, takeEnd: 10).visible.map(QuestionWords.asker), ["Ravi"])
    }

    func testACardWithNobodyToNameHasNoNameLine() {
        let with = StageCards.Question(text: "Where do the clips go?", name: "")
        var without = with
        without.noAskerLine = true
        let art = RoomOverlayArt(canvas: CGSize(width: 1920, height: 1080))
        XCTAssertLessThan(art.questionHeight(without), art.questionHeight(with), "on every picture")
        XCTAssertEqual(PresenterRules.questionCard(without), ["text": with.text, "name": "", "noName": "1"], "the laptop\u{2019}s page is told")
        XCTAssertEqual(PresenterRules.questionCard(with), ["text": with.text, "name": ""])
    }

    func testTheWebPageIsToldWhoAddedIt() {
        XCTAssertNil(CoHostRules.addedOnWeb(question(), hostName: "Ada"))
        XCTAssertEqual(CoHostRules.addedOnWeb(question(author: "Host"), hostName: "Ada"),
                       .init(id: "host", name: "Ada", asker: ""))
        XCTAssertEqual(CoHostRules.addedOnWeb(question("Ravi", addedBy: "Priya \u{00B7} Moderator", addedByID: "c1"), hostName: nil),
                       .init(id: "c1", name: "Priya", asker: "Ravi"))
    }

    // MARK: The press

    private final class Engine: RoomQuestionEngine {
        var sent: [String] = []
        var refusal: String?
        /// Held back until the test lets it go.
        var wait: CheckedContinuation<Void, Never>?
        var holds = false
        var roomFacts = RoomEngineFacts(isOpen: true, isLive: true, isSettled: true, isRecording: false)
        func addRoomQuestion(_ text: String, name: String) async -> String? {
            sent.append("\(text)|\(name)")
            if holds { await withCheckedContinuation { wait = $0 } }
            return refusal
        }
        func roomTakeElapsed() -> TimeInterval? { nil }
        func putRoomQuestion(_ id: String) {}
        func takeRoomQuestionDown() {}
        func removeRoomQuestion(_ id: String) {}
        func answerRoomQuestion(_ id: String) {}
        func roomQuestionIsOnScreen(_ id: String) -> Bool { false }
        func reopenRoomQuestion(_ id: String, onScreen: Bool) {}
        func askFromRoomChat(_ messageID: String) {}
        func retryRoomServices() {}
        func postRoomNote(_ text: String, take: Double?) async -> Bool { false }
        func saveRoomNote(_ text: String) -> Bool { false }
        func changeRoomNote(_ id: String, text: String?) async -> Bool { false }
    }

    func testTheWordsStayUntilTheServiceSaysYes() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ask-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = FakeRoom()
        let ask = Engine()
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Room A"))
        let presses = RoomQuestionPresses(engine: ask, visit: visit)
        var actions = RoomActions()
        presses.wire(&actions)
        let draft = visit.state.askDraft
        (draft.text, draft.name) = (" Where do the clips go? ", "Ravi")

        ask.refusal = QuestionsRules.addFailed
        actions.addQuestion()
        await presses.task?.value
        XCTAssertEqual([draft.text, draft.name], [" Where do the clips go? ", "Ravi"])
        XCTAssertEqual(draft.problem, QuestionsRules.addFailed)

        ask.refusal = nil
        ask.holds = true
        actions.addQuestion()
        actions.addQuestion()   // pressed twice
        while ask.wait == nil { await Task.yield() }
        XCTAssertTrue(draft.busy)
        XCTAssertNil(draft.problem)
        ask.wait?.resume()
        await presses.task?.value
        XCTAssertEqual(ask.sent, ["Where do the clips go?|Ravi", "Where do the clips go?|Ravi"], "the refused one, and one more")
        XCTAssertEqual([draft.text, draft.name], ["", ""])
        XCTAssertFalse(draft.busy)

        // Typed while it was on its way: that stays.
        ask.wait = nil
        draft.text = "one"
        actions.addQuestion()
        while ask.wait == nil { await Task.yield() }
        draft.text = "one more thing"
        ask.wait?.resume()
        await presses.task?.value
        XCTAssertEqual(draft.text, "one more thing")
    }
}
