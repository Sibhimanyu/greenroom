import XCTest

/// Send suggests the people who helped in the room.
final class RoomSendTeamRulesTests: XCTestCase {
    private let ada = RoomSend.Teammate(email: "ada@x.com", name: "Ada King", role: "Operator")

    func testTheAnswerIsReadAndOddRowsAreLeftOut() {
        let json = #"{"team":[{"email":"a@x.com","name":"","role":"moderator","has":true},{"email":"A@x.com","role":"operator"},"#
            + #"{"email":"b@x.com","name":"B","role":"owner"},{"name":"no address","role":"presenter"}]}"#
        XCTAssertEqual(RoomSendTeamRules.parse(Data(json.utf8)),
                       [RoomSend.Teammate(email: "a@x.com", name: "a@x.com", role: "Moderator", has: true)])
        XCTAssertEqual(RoomSendTeamRules.parse(Data("nope".utf8)), [])
    }

    func testARowOnlyForSomebodyWithoutAccess() {
        var send = RoomSend(name: "Talk")
        send.team = [ada, RoomSend.Teammate(email: "b@x.com", name: "B", role: "Presenter", has: true),
                     RoomSend.Teammate(email: "C@x.com", name: "C", role: "Presenter")]
        send.people = [.init(email: "c@x.com", state: "Can watch")]
        XCTAssertEqual(send.teamToSend, [ada])
    }

    func testSuggestionsPutTheTeamFirstAndStayShutUntilTyping() {
        let other = PersonSuggestion(email: "adam@x.com", name: "Adam", recent: true)
        let found: [PeopleFieldRules.Row] = [.person(other), .person(PersonSuggestion(email: "ada@x.com", name: nil, recent: false))]
        XCTAssertEqual(RoomSendTeamRules.rows(team: [ada], found: found, token: "", exclude: []), [])
        XCTAssertEqual(RoomSendTeamRules.rows(team: [ada], found: found, token: "king", exclude: []).first,
                       .person(PersonSuggestion(email: "ada@x.com", name: "Ada King", recent: false)))
        XCTAssertEqual(RoomSendTeamRules.rows(team: [ada], found: found, token: "ad", exclude: []).count, 2)
        XCTAssertEqual(RoomSendTeamRules.rows(team: [], found: found, token: "", exclude: []), found)
    }
}

@MainActor final class RoomSendTeamTests: XCTestCase {
    func testTheTeamIsAskedOnceTheRecordingHasAnIdAndSendingListsThem() async {
        let cloud = RoomSendStandIn()
        let sender = RoomSender { cloud }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/talk.mp4")
        let folder = file.deletingLastPathComponent().path
        cloud.team = [RoomSend.Teammate(email: "ada@x.com", name: "Ada", role: "Operator")]
        sender.open(.init(file: file, name: "Talk", length: 60, others: 0, received: false))
        sender.remake()
        XCTAssertEqual(sender.shown?.team, [], "not in the cloud yet: nothing is asked")
        XCTAssertEqual(cloud.teamAsks, 0)

        cloud.records[folder] = RoomSendStandIn.record(folder, session: "S1")
        sender.remake()
        await sender.teamLooking?.value
        sender.remake()
        sender.remake()
        XCTAssertEqual(cloud.teamAsks, 1)
        XCTAssertEqual(sender.shown?.teamToSend.map(\.email), ["ada@x.com"])

        sender.add("ada@x.com")
        sender.remake()
        XCTAssertEqual(sender.shown?.teamToSend, [])
        XCTAssertEqual(sender.shown?.people.map(\.email), ["ada@x.com"])
    }
}
