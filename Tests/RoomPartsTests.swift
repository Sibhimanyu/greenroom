import XCTest

/// "Describe it": which parts each picture is made of, over a whole text.
final class RoomPartsTests: XCTestCase {
    func testACorrectionMovesTheListAndLeavesTheFirstPlaceEmpty() {
        let read = RoomPartsRead.read("show the chat and my slides on the tv no wait that's for the recording")
        XCTAssertEqual(read.parts(.recording), [.screen, .chat])
        XCTAssertEqual(read.parts(.audience), [])
        XCTAssertEqual(read.emptied, [.audience])
    }

    func testTheSameButWithoutWorksEitherWayRound() {
        for words in ["audience screen the same as the recording minus my face. the recording is screen, chat and me",
                      "the recording is screen chat and me the projector gets the same without my camera"] {
            let read = RoomPartsRead.read(words)
            XCTAssertEqual(read.parts(.audience), [.screen, .chat], words)
            XCTAssertEqual(read.parts(.recording), [.screen, .chat, .me], words)
        }
        XCTAssertEqual(RoomPartsRead.read("the projector shows the slides and the recording is that plus the questions and me")
            .parts(.recording), [.screen, .question, .me])
    }

    func testARemarkAndTheRoomAreNotParts() {
        XCTAssertEqual(RoomPartsRead.read("they're going to be in front of me either way, I think that's it").specs, [:])
        XCTAssertEqual(RoomPartsRead.read("the audience screen should be the same as the room").parts(.audience), [])
        XCTAssertEqual(RoomPartsRead.read("I\u{2019}d like the recording to have the slides").parts(.recording), [.screen])
    }

    func testUnpunctuatedDictationIsCutIntoOverlappingRuns() {
        let words = (1...120).map { "w\($0)" }.joined(separator: " ")
        let runs = RoomLongText.sentences(words)
        XCTAssertGreaterThan(runs.count, 3)
        XCTAssertTrue(runs.allSatisfy { $0.split(separator: " ").count <= 30 })
        XCTAssertTrue(runs.last?.hasSuffix("w120") == true)
    }
}
