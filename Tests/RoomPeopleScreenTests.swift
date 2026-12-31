import XCTest

final class RoomPeopleScreenTests: XCTestCase {
    @MainActor private func room(_ people: [RoomPerson]) -> RoomModel {
        var m = SampleRoomStore(state: "room-remote-people").current!
        m.people = people
        m.knocks = []
        m.waiting = []
        return m
    }

    @MainActor func testYouAreNeverOnItAndOnlyRemotePeopleAre() {
        let m = room([RoomPerson(id: "you", name: "You", tint: .sage, place: "This Mac", isYou: true),
                      RoomPerson(id: "zoom:1", name: "Maya", tint: .wheat, place: "Somewhere else", isRemote: true),
                      RoomPerson(id: "zoom:2", name: "Ravi", tint: .wheat, place: "Somewhere else", isRemote: true, cameraOn: false)])
        let content = RoomPeopleScreenContent.from(m, talking: ["zoom:1"])
        XCTAssertEqual(content.people.map(\.label), ["Maya", "Ravi, no camera"])
        XCTAssertEqual(content.people.map(\.isTalking), [true, false])
    }

    @MainActor func testWhoIsAtTheDoor() {
        var m = room([])
        m.waiting = [RoomKnock(id: "zoom:9", name: "Noor", detail: "")]
        XCTAssertEqual(RoomPeopleScreenContent.from(m, talking: []).door?.name, "Noor")
        XCTAssertTrue(RoomPeopleScreenContent.from(m, talking: []).people.isEmpty)
    }

    func testEveryoneStaysLarge() {
        for size in [CGSize(width: 900, height: 620), CGSize(width: 1840, height: 1000), CGSize(width: 500, height: 900)] {
            let area = CGRect(origin: .zero, size: size).insetBy(dx: -0.5, dy: -0.5)
            for count in [1, 2, 3, 5, 9, 25] {
                let places = RoomPeopleScreenContent.places(count, in: size, gap: 16)
                XCTAssertEqual(places.count, count)
                for (index, tile) in places.enumerated() {
                    XCTAssertEqual(tile.width / tile.height, 16.0 / 9, accuracy: 0.01)
                    XCTAssertTrue(area.contains(tile), "\(count) in \(size)")
                    XCTAssertFalse(places.dropFirst(index + 1).contains { $0.intersects(tile) })
                }
                let all = places.dropFirst().reduce(places[0]) { $0.union($1) }
                XCTAssertEqual(all.midX, size.width / 2, accuracy: 1)
                XCTAssertEqual(all.midY, size.height / 2, accuracy: 1)
            }
        }
    }

    func testEachPersonIsAskedForOnceAtTheLargerSize() {
        let plan = RoomPeopleScreenDemand.adding(to: [1: .init(tier: .p720), 2: .init(tier: .p90, needed: false)],
                                                 cameraOn: [1, 2, 3])
        XCTAssertEqual(plan.count, 3)
        XCTAssertEqual(plan[1]?.tier, .p720)
        XCTAssertEqual(plan[2], .init(tier: .p360))
        XCTAssertEqual(plan[3]?.tier, .p360)
    }

    // MARK: Nothing private on either screen

    func testNeitherScreenCanShowWhatIsPrivate() throws {
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        model.chat = [
            RoomChatLine(id: "1", name: "Maya", text: "secret", privateWith: "Maya"),
            RoomChatLine(id: "2", name: "Omar", text: "hello", toEveryone: true),
        ]
        model.knocks = [RoomKnock(id: "k", name: "Noor", detail: "")]
        let people = RoomPeopleScreenContent.from(model, talking: [])
        XCTAssertEqual(people.chat.map(\.text), ["hello"])
        XCTAssertFalse(people.people.contains { $0.name == "Noor" })
        XCTAssertEqual(RoomAudienceRules.screenLines(model.chat, before: [], removed: []).map(\.text), ["hello"])

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func read(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        // The audience page is given no note, door or private thing to draw.
        let page = try read("App/UI/Rooms/PeopleScreen/AudienceScreenView.swift")
        for word in ["knocks", "waiting", "notes", "feedback", "privateWith", "RoomModel"] {
            XCTAssertFalse(page.contains(word), word)
        }
        XCTAssertTrue(try read("App/UI/Rooms/Live/RoomModelMaking+Screens.swift").contains("$0.status != .hidden"))
        // The room's share is our own capture, which leaves out every window of this app on every display; the
        // call's own screen share, which would not, is never asked for from a room.
        XCTAssertTrue(try read("App/Stage/StageScreenSource.swift")
            .contains("excludingApplications: own + hidden + zoom"))
        let rooms = root.appendingPathComponent("App/UI/Rooms")
        for case let file as URL in FileManager.default.enumerator(at: rooms, includingPropertiesForKeys: nil)!
            where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for call in ["startShare(", "startMonitorShare", ".shareDisplay("] {
                XCTAssertFalse(text.contains(call), "\(file.lastPathComponent): \(call)")
            }
        }
    }

    func testWhatIsOutInItsOwnWindowIsNotOnTheSecondDisplay() {
        XCTAssertEqual(SecondDisplayRules.shown([.chat, .everyone], out: []), [.everyone, .chat])
        XCTAssertEqual(SecondDisplayRules.shown([.everyone, .chat], out: [.chat]), [.everyone],
                       "out in its own window, it is not here as well")
    }

    /// Unplugged while you were writing: the message is the room's, not the screen's.
    @MainActor func testAHalfWrittenMessageOutlivesTheScreen() {
        var screens = RoomScreens()
        let laptop = ScreenSeen(identity: ScreenIdentity(uuid: "lap")), other = ScreenSeen(identity: ScreenIdentity(uuid: "a"))
        screens.handle(.open([]))
        screens.handle(.world(ScreenWorld(screens: [laptop, other], roomScreen: "lap"), at: 0))
        screens.handle(.show("a", .mine([.chat], own: nil)))
        var model = SampleRoomStore(state: "room-remote-people").current!
        model.chatPanel.draft.text = "Half a mess"
        screens.handle(.world(ScreenWorld(screens: [laptop], roomScreen: "lap"), at: 9))
        XCTAssertNil(screens.peopleOn)
        XCTAssertEqual(model.chatPanel.draft.text, "Half a mess")
    }
}

