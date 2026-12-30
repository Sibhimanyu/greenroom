//
//  RoomScreenRolesTests.swift
//
//  Screens by role (day 28): what an older room's displays become, what is written for an older build, and a screen
//  being given to a display, moved, laid out and removed.
//

import XCTest

final class RoomScreenRolesTests: XCTestCase {
    private let lg = ScreenIdentity(uuid: "lg", name: "LG TV", vendor: 1, model: 1, serial: 1)
    private let dell = ScreenIdentity(uuid: "dell", name: "DELL", vendor: 2, model: 2, serial: 2)
    private let benq = ScreenIdentity(uuid: "benq", name: "BenQ", vendor: 3, model: 3, serial: 3)

    /// A room as day 27 wrote it: a layout on each display, no screens.
    private func old(_ screens: String, more: String = "") throws -> RoomSetup {
        let json = """
        {"uses":{"audience":true,"second":true,"pieces":["chat"]},"audience":{"wanted":["room"]},\(more)
         "screens":[\(screens)]}
        """
        return try JSONDecoder().decode(RoomSetup.self, from: Data(json.utf8))
    }

    private func oldDisplay(_ id: String, mine pieces: [SecondPiece]) -> String {
        let show = String(data: try! JSONEncoder().encode(DisplayShow.mine(pieces, own: nil)), encoding: .utf8)!
        return "{\"identity\":{\"uuid\":\"\(id)\",\"name\":\"\(id)\",\"vendor\":0,\"model\":0,\"serial\":0},\"show\":\(show)}"
    }

    func testEveryPrivateLayoutBecomesAScreenAndEqualOnesAreOne() throws {
        let setup = try old([oldDisplay("a", mine: [.everyone]), oldDisplay("b", mine: [.chat, .speaker]),
                             oldDisplay("c", mine: [.everyone])].joined(separator: ","))
        XCTAssertEqual(setup.myScreens.map(\.id), ["mine", "mine2"])
        XCTAssertEqual(setup.myScreens.map { Set($0.pieces) }, [[.everyone], [.chat, .speaker]])
        XCTAssertEqual(setup.screens.map(\.role), ["mine", "mine2", "mine"])
        // Nothing on any display changes by the update.
        XCTAssertEqual(setup.screens.map(\.show), [.mine([.everyone], own: nil), .mine([.chat, .speaker], own: nil),
                                                   .mine([.everyone], own: nil)])
    }

    func testARoomWithNoDisplaysHasMyScreenFromWhatItHeld() throws {
        let setup = try old("")
        XCTAssertEqual(setup.myScreens, [RoomMyScreen(id: "mine", pieces: [.chat])])
    }

    func testReadingTwiceIsTheSameAndAnOlderBuildStillReadsIt() throws {
        var setup = try old([oldDisplay("a", mine: [.everyone]), oldDisplay("b", mine: [.speaker])].joined(separator: ","))
        setup.edit(.rename("mine2", "Chat screen"))
        let data = try JSONEncoder().encode(setup)
        XCTAssertEqual(try JSONDecoder().decode(RoomSetup.self, from: data), setup)
        // What day 27 read: the pieces of the first, and each display's resolved layout.
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((written["uses"] as? [String: Any])?["pieces"] as? [String], ["everyone"])
        let screens = try XCTUnwrap(written["screens"] as? [[String: Any]])
        XCTAssertTrue(screens.allSatisfy { $0["show"] != nil && $0["use"] as? String == "people" })
    }

    func testMoreThanFourLayoutsLeaveTheRestToBeAsked() throws {
        let kinds: [[SecondPiece]] = [[.everyone], [.speaker], [.chat], [.list], [.questions]]
        let setup = try old(kinds.enumerated().map { oldDisplay("d\($0.offset)", mine: $0.element) }.joined(separator: ","))
        XCTAssertEqual(setup.myScreens.count, 4)
        XCTAssertNil(setup.screens.last?.role)
    }

    // MARK: A display is given a screen

    private func open(_ setup: RoomSetup, _ here: [ScreenIdentity]) -> RoomScreens {
        var rules = RoomScreens()
        rules.handle(setup.opening)
        let seen = here.enumerated().map { ScreenSeen(identity: $0.element, x: Double($0.offset), size: 1) }
        rules.handle(.world(ScreenWorld(screens: seen, roomScreen: "mac"), at: 0))
        return rules
    }

    func testSeveralDisplaysMayHaveTheSameScreenOfYours() {
        var rules = open(RoomSetup(), [lg, dell])
        rules.handle(.give("lg", .mine("mine")))
        rules.handle(.give("dell", .mine("mine")))
        XCTAssertEqual(rules.mine.map(\.id), ["lg", "dell"])
        XCTAssertEqual(rules.answers.map(\.role), ["mine", "mine"])
    }

    func testTwoEqualDisplaysOfAnOldRoomBothStayOn() throws {
        var setup = try old([oldDisplay("a", mine: [.speaker]), oldDisplay("b", mine: [.speaker])].joined(separator: ","))
        XCTAssertEqual(setup.myScreens.map(\.id), ["mine"])
        let here = setup.screens.map(\.identity)
        var rules = open(setup, here)
        // Each is confirmed as it is met again, and neither takes the other\u{2019}s away.
        while let ask = rules.ask { rules.handle(.give(ask.id, .mine(try XCTUnwrap(ask.role)))) }
        XCTAssertEqual(rules.mine.map(\.id), ["a", "b"])
        XCTAssertEqual(rules.mine.map(\.pieces), [[.speaker], [.speaker]])
        setup.took(rules)
        XCTAssertEqual(setup.screens.map(\.role), ["mine", "mine"])
    }

    func testAnAddedScreenIsGalleryAndChatWithAFreeTitle() {
        var setup = RoomSetup()
        setup.edit(.rename("mine", "My second screen"))
        setup.edit(.add)
        XCTAssertEqual(setup.myScreens.last?.pieces, SecondPiece.first)
        XCTAssertEqual(setup.myScreens.map { RoomScreenRoles.title($0.id, in: setup.myScreens) },
                       ["My second screen", "My screen"])
        setup.edit(.add); setup.edit(.add); setup.edit(.add)
        XCTAssertEqual(setup.myScreens.count, RoomScreenRoles.most)
    }

    func testSeveralDisplaysMayBeTheAudienceScreen() {
        var rules = open(RoomSetup(), [lg, dell])
        rules.handle(.give("lg", .audience))
        rules.handle(.give("dell", .audience))
        XCTAssertEqual(rules.audienceOn, ["lg", "dell"])
    }

    func testTheLayoutIsTheScreensSoAnotherDisplayShowsTheSameDesign() {
        var setup = RoomSetup()
        setup.edit(.layout("mine", [.speaker], own: nil))
        var rules = open(setup, [lg])
        rules.handle(.give("lg", .mine("mine")))
        XCTAssertEqual(rules.mine.map(\.pieces), [[.speaker]])
        setup.took(rules)
        setup.give(display: "lg", .nothing)
        var second = open(setup, [dell])
        second.handle(.give("dell", .mine("mine")))
        XCTAssertEqual(second.mine.map(\.pieces), [[.speaker]])
    }

    func testAPressOnADisplaysLayoutChangesItsScreen() {
        var rules = open(RoomSetup(), [lg, dell])
        rules.handle(.give("lg", .mine("mine")))
        rules.handle(.give("dell", .mine("mine2")))
        XCTAssertEqual(rules.roles.map(\.id), ["mine", "mine2"], "New screen for me")
        rules.handle(.show("dell", .mine([.list], own: nil)))
        XCTAssertEqual(rules.roles.map(\.pieces), [SecondPiece.first, [.list]])
        XCTAssertEqual(rules.mine.map(\.pieces), [SecondPiece.first, [.list]])
        XCTAssertEqual(rules.uses?.pieces, SecondPiece.first, "the first screen's is what older builds read")
    }

    func testAKnownDisplayConfirmsItsScreenEvenWhileAnotherHasIt() {
        var rules = open(RoomSetup(), [lg, dell])
        rules.handle(.give("lg", .mine("mine")))
        rules.handle(.give("dell", .audience))
        var setup = RoomSetup()
        setup.took(rules)
        XCTAssertEqual(open(setup, [lg]).ask?.role, "mine")
        var other = open(setup, [benq])
        other.handle(.give("benq", .mine("mine")))
        other.handle(.world(ScreenWorld(screens: [benq, lg].map { ScreenSeen(identity: $0, size: 1) },
                                        roomScreen: "mac"), at: 100))
        XCTAssertEqual(other.ask?.id, "lg")
        XCTAssertEqual(other.ask?.role, "mine")
    }

    func testRemovingAScreenTakesItOffItsDisplay() {
        var setup = RoomSetup()
        var rules = open(setup, [lg, dell])
        rules.handle(.give("lg", .mine("mine")))
        rules.handle(.give("dell", .mine("mine2")))
        setup.took(rules)
        setup.edit(.remove("mine2"))
        XCTAssertEqual(setup.myScreens.map(\.id), ["mine"])
        XCTAssertEqual(setup.screens.map(\.identity.uuid), ["lg"])
        rules.handle(.screens(setup.myScreens))
        XCTAssertEqual(rules.mine.map(\.id), ["lg"])
    }

    func testTheLastScreenOfYoursStaysAndRemovingTheFirstMovesTheNextUp() {
        var setup = RoomSetup()
        setup.edit(.remove("mine"))
        XCTAssertEqual(setup.myScreens.map(\.id), ["mine"])
        setup.edit(.add)
        setup.edit(.layout("mine2", [.list], own: nil))
        setup.edit(.remove("mine"))
        XCTAssertEqual(setup.myScreens.map(\.id), ["mine2"])
        XCTAssertEqual(setup.uses?.pieces, [.list])
        XCTAssertEqual(RoomScreenRoles.title("mine2", in: setup.myScreens), "My screen")
    }

    // Each window asks for video by its own name, so one going does not take the other\u{2019}s.
    func testTwoWindowsAskForVideoSideBySide() {
        let had = RoomPeopleScreenDemand.askers
        defer { RoomPeopleScreenDemand.askers = had }
        RoomPeopleScreenDemand.askers = ["people screen a", "people screen b"]
        RoomPeopleScreenDemand.askers.remove("people screen a")
        XCTAssertTrue(RoomPeopleScreenDemand.isUp)
    }

    // MARK: As a change

    func testTheChangesAreDoneAndRefused() {
        let room = SavedRoom(name: "R")
        let facts = RoomChangeFacts()
        var list = RoomSetup().myScreens
        RoomScreenRoles.apply(.add, to: &list)
        let done = RoomChangeRules.apply([.myScreens(list), .displayRole(lg, .mine("mine2"))], to: room, facts)
        XCTAssertEqual(done.refused.map(\.reason), [])
        XCTAssertEqual(done.room.setup?.screens.first?.role, "mine2")
        let refused = RoomChangeRules.apply([.myScreens([]), .displayRole(lg, .mine("mine9"))], to: room, facts)
        XCTAssertEqual(refused.refused.count, 2)
    }
}
