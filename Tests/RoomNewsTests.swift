import XCTest

final class RoomNewsTests: XCTestCase {
    private func room() -> RoomModel { RoomModel(room: SavedRoom(name: "Hall")) }

    func testWhatIsSaid() {
        let quiet = room()
        var next = quiet
        next.knocks = [RoomKnock(id: "1", name: "Omar", detail: "")]
        next.recording = RoomTake(seconds: 0)
        XCTAssertEqual(RoomNewsRules.news(from: quiet, to: next), ["Omar is waiting to come in", "Recording started"])

        var paused = next
        paused.recording?.paused = true
        XCTAssertEqual(RoomNewsRules.news(from: next, to: paused), ["Recording paused"])

        var stopped = paused
        stopped.recording = nil
        stopped.justSaved = RoomSavedTake(seconds: 5, line: "Monday, today 10:16")
        XCTAssertEqual(RoomNewsRules.news(from: paused, to: stopped), ["Recording stopped", "Saved, Monday, today 10:16"])
        XCTAssertEqual(RoomNewsRules.news(from: stopped, to: stopped), [])
    }

    func testMessagesAndQuestionsAreCounted() {
        let quiet = room()
        var next = quiet
        next.chat = [RoomChatLine(id: "a", name: "Maya", text: "Hi"), RoomChatLine(id: "b", name: "You", text: "Hello", mine: true)]
        next.questions = [RoomQuestionLine(id: "q", text: "Why?", asker: "Ravi", votes: 0)]
        let came = RoomNewsRules.arrivals(from: quiet, to: next)
        XCTAssertEqual(came.messages, 1)
        XCTAssertEqual(came.questions, 1)
        XCTAssertEqual(RoomNewsRules.counted(messages: 3, questions: 1), "3 new messages, 1 new question")
        XCTAssertNil(RoomNewsRules.counted(messages: 0, questions: 0))
    }
}
