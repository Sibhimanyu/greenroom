import XCTest

/// Day 28: two tiers. Participants are in the room as people; the team is what you handle yourself.
final class RoomTeamTierTests: XCTestCase {
    private func person(_ id: String, pass: RoomPerson.Pass = .stage, mine: Bool = false, second: Bool = false,
                        remote: Bool = false, menu: [RoomPersonMenu]? = nil) -> RoomPerson {
        RoomPerson(id: id, name: id, tint: .oat, pass: pass, place: "", isYou: id == "you", isRemote: remote,
                   isYourDevice: mine, isSecondCamera: second, menu: menu)
    }

    /// Given out of order, to see the team put in its own.
    private func model() -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        var joining = person("joining:9", pass: .crew, menu: [.remove])
        joining.place = RoomHelperCodeRules.joining
        var presented = person("zoom:2", remote: true, menu: [.makeParticipant, .remove])
        presented.presence = RoomPersonPresence(ref: "r", callID: "zoom:2", pageOpen: true, role: .moderator)
        var away = person("laptop:2")
        away.away = RoomPersonAway()
        m.people = [person("you"),
                    person("direct:phone", mine: true, second: true, remote: true, menu: [.stopCamera, .turnMicOn, .remove]),
                    person("crew:op", pass: .crew, menu: [.message, .makeModerator, .remove]),
                    person("crew:mod", pass: .crew, menu: [.message, .makeOperator, .remove]),
                    person("laptop:1"), presented, person("direct:guest", remote: true), person("moving:k", remote: true),
                    joining, away]
        return m
    }

    func testWhoIsOfWhichTier() {
        let m = model()
        XCTAssertEqual(m.participants.map(\.id), ["you", "zoom:2", "direct:guest", "moving:k"])
        XCTAssertEqual(m.team.map(\.id), ["laptop:1", "laptop:2", "direct:phone", "crew:mod", "joining:9", "crew:op"],
                       "presenters, your cameras, moderators, operators")
        XCTAssertEqual(m.people.first { $0.id == "zoom:2" }?.tier, .participant, "a role is a tag")
        XCTAssertEqual(person("second-camera", mine: true, second: true).tier, .team)
        XCTAssertEqual(person("phone", mine: true).tier, .team)
    }

    func testTheTeamIsNeitherCountedNorShownNorNamed() {
        let m = model()
        XCTAssertEqual(m.counted.map(\.id), m.participants.map(\.id))
        XCTAssertEqual(RoomNamesRules.people(m) { _ in nil }.map(\.id), m.participants.map(\.id))
        XCTAssertEqual(RoomNamesRules.people(m) { _ in nil }.first { $0.id == "zoom:2" }?.role, "Moderator")
        let others = ["zoom:2", "direct:guest", "moving:k"]
        XCTAssertEqual(m.people.filter(RoomFacesRules.isFace).map(\.id), others)
        XCTAssertEqual(RoomPeopleScreenContent.from(m, talking: []).people.map(\.id), others)
        XCTAssertEqual(RoomPeopleWindowRules.people(m, talking: []).map(\.id), others + ["you"])
        XCTAssertEqual(RoomSeenRules.listForEveryone(m).people.map(\.id), m.participants.map(\.id))
        XCTAssertTrue(RoomSeenRules.listForEveryone(m).team.isEmpty)
    }

    func testOnlyYourCameraIsNotSomebodyElse() {
        var m = RoomModel(room: SavedRoom(name: "Hall"))
        m.people = [person("you"), person("direct:phone", mine: true, second: true, remote: true, menu: [.mute])]
        XCTAssertFalse(m.hasRemote)
        XCTAssertFalse(m.hasSomebodyElse)
        XCTAssertFalse(m.offersGallery)
        XCTAssertEqual(m.mutable, [])
    }

    func testATeamRowShowsOnlyWhatItsRoleHas() {
        let rows = Dictionary(uniqueKeysWithValues: model().people.map { ($0.id, [$0.hasMic, $0.hasCamera]) })
        XCTAssertEqual(rows["zoom:2"], [true, true])
        XCTAssertEqual(rows["direct:phone"], [true, false], "its microphone")
        XCTAssertEqual(rows["crew:op"], [false, false])
        XCTAssertEqual(rows["laptop:1"], [false, false])
        let usb = person("second-camera", mine: true, second: true, menu: [.stopCamera])
        XCTAssertFalse(usb.hasMic, "a camera with no microphone of its own shows none")
    }

    func testWhoToWriteToIsUnderTwoNames() {
        let people = [RoomChatPerson(id: "crew:1", name: "Omar", team: true), RoomChatPerson(id: "zoom:1", name: "Maya"),
                      RoomChatPerson(id: "laptop", name: "Kit", team: true), RoomChatPerson(id: "zoom:2", name: "Li")]
        let menu = RoomChatRules.menu(people)
        XCTAssertEqual(menu.map(\.person.name), ["Maya", "Li", "Omar", "Kit"])
        XCTAssertEqual(menu.map(\.heading), ["Participants", nil, "Team", nil])
        XCTAssertEqual(RoomChatRules.menu([people[0]]).map(\.heading), ["Team"])
    }

    func testTheWebIsToldTheTierAndOffersNothingOnYourOwnCamera() {
        var m = model()
        m.phase = .live
        let rows = RoomWebControls.make(m, hostName: "Ada", share: nil).people ?? []
        XCTAssertEqual(rows.filter { $0.tier == "team" }.map(\.id),
                       ["direct:phone", "crew:op", "crew:mod", "laptop:1", "joining:9", "laptop:2"])
        XCTAssertTrue(rows.filter { $0.tier == nil }.map(\.id).contains("zoom:2"))
        XCTAssertNil(rows.first { $0.id == "joining:9" }?.remove, "on the way in: listed only")
        let phone = rows.first { $0.id == "direct:phone" }
        XCTAssertNil(phone?.remove)
        XCTAssertNil(phone?.sound)
        var removed: [String] = []
        var actions = RoomActions()
        actions.removeConfirmed = { removed.append($0) }
        _ = RoomWebControls.perform(.remove("direct:phone"), from: .init(role: CoHostRules.roleOperator, owner: true),
                                    model: m, hostName: "Ada", share: nil, actions: actions)
        XCTAssertEqual(removed, [])
    }
}
