import XCTest

/// A person's card by their state: what it offers, what asking says, and the popped-out window's own card.
@MainActor final class RoomPersonCardTests: XCTestCase {
    private func maya(_ menu: [RoomPersonMenu]) -> RoomPerson {
        RoomPerson(id: "zoom:1", name: "Maya Rao", tint: .wheat, place: "Participant", isRemote: true, menu: menu)
    }

    func testTheEntriesFollowTheirSoundAndCamera() {
        XCTAssertEqual(RoomPersonMenu.devices(hasSound: true, muted: false, cameraOn: true), [.mute, .stopVideo])
        XCTAssertEqual(RoomPersonMenu.devices(hasSound: true, muted: true, cameraOn: false), [.askUnmute, .askVideo])
        XCTAssertEqual(RoomPersonMenu.devices(hasSound: false, muted: true, cameraOn: true), [.stopVideo])
        XCTAssertEqual(RoomPersonMenu.devices(hasSound: false, muted: false, cameraOn: false), [.askVideo])
    }

    func testTheCardsTitlesCarryTheFirstName() {
        let person = maya([.mute, .askUnmute, .stopVideo, .askVideo])
        XCTAssertEqual(person.cardEntries.map(person.cardTitle),
                       ["Mute Maya", "Ask Maya to unmute", "Turn off Maya\u{2019}s camera", "Ask Maya to turn on their camera"])
        XCTAssertEqual([RoomPersonMenu.askUnmute, .stopVideo, .askVideo].map(\.title),
                       ["Ask to unmute", "Turn off camera", "Ask to turn on camera"])
    }

    func testAskingIsSaidAndSoIsARefusal() {
        XCTAssertEqual(RoomPersonMenu.askUnmute.said("Maya Rao", done: true), "Asked Maya to unmute")
        XCTAssertEqual(RoomPersonMenu.stopVideo.said("Maya Rao", done: true), "Turned off Maya\u{2019}s camera")
        XCTAssertEqual(RoomPersonMenu.askVideo.said("Maya Rao", done: false),
                       "Couldn\u{2019}t ask Maya to turn on their camera.")
        XCTAssertNil(RoomPersonMenu.remove.said("Maya Rao", done: true))
    }

    func testAPressReachesTheCallAndIsSaid() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("card-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = FakeRoom()
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        var model = RoomModel(room: visit.library.rooms[0])
        model.people = [maya([.askUnmute, .stopVideo, .askVideo])]
        let door = RoomEntrance(engine: engine, visit: visit)
        door.shown = { model }
        var said: [String] = []
        door.sayBriefly = { said.append($0) }
        var actions = RoomActions()
        door.wire(&actions)

        for entry in [RoomPersonMenu.askUnmute, .stopVideo, .askVideo] { actions.personMenu("zoom:1", entry) }
        XCTAssertEqual(engine.asked, ["askUnmute 1", "stopVideo 1", "askVideo 1"])
        // Turned off is said once their camera is off, not at the press.
        XCTAssertEqual(said, ["Asked Maya to unmute", "Asked Maya to turn on their camera"])
        var page = model
        page.people[0].cameraOn = false
        door.waits(&page)
        XCTAssertEqual(said.last, "Turned off Maya\u{2019}s camera")
        engine.refusesAsks = true
        actions.personMenu("zoom:1", .askUnmute)
        XCTAssertEqual(visit.state.toast?.text, "Couldn\u{2019}t ask Maya to unmute.")
        XCTAssertEqual(visit.state.toast?.passes, false, "a press from the web reads it as failed")

        model.people = [RoomPerson(id: "direct:a", name: "Ana", tint: .oat, place: "Participant", isRemote: true,
                                   menu: [.askUnmute, .askVideo])]
        door.sayBriefly = nil
        actions.personMenu("direct:a", .askVideo)
        XCTAssertEqual(visit.state.toast?.text, "Asked Ana to turn on their camera")
        XCTAssertEqual(visit.state.toast?.passes, true)
    }

    func testTheWindowsCardIsItsOwn() {
        var room = RoomModel(room: SavedRoom(name: "Hall"))
        room.people = [maya([.mute])]
        let card = RoomWindowCard()
        var draws = 0
        card.changed = { draws += 1 }
        var opened: [String] = [], backs = 0, closed = 0, putAway = 0
        var base = RoomActions()
        base.openPerson = { opened.append($0) }
        base.closePerson = { backs += 1 }
        base.closeCard = { closed += 1 }
        base.peopleBringBack = { putAway += 1 }
        let actions = card.actions(base, room: room)

        actions.openPerson("zoom:1")
        XCTAssertEqual(card.model(room).openPerson?.name, "Maya Rao")
        XCTAssertEqual(draws, 1)
        XCTAssertNil(room.personOpen)
        XCTAssertEqual(opened, [], "the card beside the picture is not opened")

        actions.closePerson()
        XCTAssertNil(card.model(room).openPerson, "Back is the list")
        XCTAssertEqual(backs, 0)

        actions.openPerson("zoom:1")
        actions.closeCard()
        XCTAssertNil(card.person)
        XCTAssertEqual(putAway, 1, "X closes the window")
        XCTAssertEqual(closed, 0, "nothing beside the picture was open")
    }

    func testTheRoomsOwnCardNeverShowsInTheWindowAndSomeoneWhoLeftTakesTheirs() {
        var room = RoomModel(room: SavedRoom(name: "Hall"))
        room.people = [maya([.mute])]
        room.personOpen = "zoom:1"
        let card = RoomWindowCard()
        XCTAssertNil(card.model(room).openPerson)

        card.actions(RoomActions(), room: room).openPerson("zoom:1")
        room.people = []
        XCTAssertNil(card.model(room).openPerson)
        XCTAssertNil(card.person)
        room.people = [maya([.mute])]
        XCTAssertNil(card.model(room).openPerson, "coming back does not open it again")
    }

    func testTheWindowsPageDrawsTheCardAndNeverWhileShown() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let page = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/People/PeoplePanel.swift"), encoding: .utf8)
        XCTAssertTrue(page.contains("panel == .people && !isShown ? model.openPerson : nil"))
        XCTAssertTrue(page.contains("opensCards: !isShown"))
    }
}
