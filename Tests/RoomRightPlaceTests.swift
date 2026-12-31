import XCTest

/// Day 26: every way in from an open room goes to the right page of Room settings, as often as it is pressed.
@MainActor final class RoomRightPlaceTests: XCTestCase {
    private var world: RoomWorld!
    private var actions = RoomActions()
    /// What was asked for each time the room's settings came up.
    private var came: [RoomSetupPart?] = []

    override func setUp() async throws {
        world = try RoomWorld()
        let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
        XCTAssertTrue(world.visit.open(id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
        world.engine.roomFacts.isLive = true
        world.engine.roomFacts.isSettled = true
        came = []
        world.panels.showSettings = { [unowned self] in
            came.append(world.visit.state.setupAsk)
            world.beat.run()
        }
        actions = RoomActions()
        world.panels.wire(&actions)
        world.beat.run()
    }

    override func tearDown() async throws { world.remove() }

    private var presses: [(String, (RoomActions) -> Void, RoomSetupPart)] {
        [("Background and look", { $0.chooseBackground() }, .you),
         ("Room settings", { $0.showRoomSettings() }, .main),
         ("Audience screen\u{2019}s Room settings", { $0.showRoomSettingsAt(.audience) }, .audience)]
    }

    func testEachPressOpensItsPage() {
        for (name, press, part) in presses {
            came = []
            press(actions)
            XCTAssertEqual(came, [part], name)
            XCTAssertEqual(world.current?.setupAsk, part, name)
        }
    }

    /// The page takes what was asked, Back changes only the page, and the same press is heard again.
    func testThePressWorksAgainAfterGoingBack() {
        for (name, press, part) in presses {
            came = []
            press(actions)
            actions.setup.tookAsk()
            XCTAssertNil(world.current?.setupAsk, name)
            press(actions)
            XCTAssertEqual(came, [part, part], name)
            XCTAssertEqual(world.current?.setupAsk, part, name)
        }
    }

    func testBackGoesToRoomSettingsFromEveryPageButTheFirst() {
        XCTAssertNil(RoomSetupPart.main.back)
        // The two screens\u{2019} pages are reached through Displays, and go back to it.
        for part in RoomSetupPart.allCases where part != .main {
            XCTAssertEqual(part.back, part == .audience || part == .second ? .displays : .main, part.title)
        }
    }

    func testAskingPutsTheOtherPanelsAway() {
        actions.chooseTab(.chat)
        actions.chooseBackground()
        XCTAssertEqual(world.visit.state.cardOpen, false)
    }

    func testTheSettingsCardShowsWhateverThePanelHeldBefore() {
        var model = RoomModel(room: SavedRoom(id: UUID(), name: "Hall"))
        model.tab = .questions
        model.peopleIsOut = true
        model.chatPanel.isOut = true
        XCTAssertEqual(model.withSettingsCard.card, .people)
        model.tab = .chat
        XCTAssertEqual(model.withSettingsCard.card, .people)
    }

    func testFromTheBarOverOtherAppsTheRoomOpensFirst() {
        for (name, press, part) in presses {
            came = []
            var did: [String] = []
            var full = actions
            full.unfold = { [unowned self] in did.append("unfold after \(came.count)") }
            press(full.keepingOut { _ in false }.openingTheRoom(for: RoomModel(room: SavedRoom(id: UUID(), name: "Hall"))))
            XCTAssertEqual(did.first, "unfold after 0", name)
            XCTAssertEqual(came, [part], name)
        }
    }

    /// The audience screen's panel in a window of its own: its button opens the room too.
    func testFromAPoppedOutPanelTheRoomOpens() {
        var did: [String] = []
        var full = actions
        full.unfold = { did.append("unfold") }
        full.keepingOut { $0 == .audience }.showRoomSettingsAt(.audience)
        XCTAssertEqual(did, ["unfold"])
        XCTAssertEqual(came, [.audience])
    }

    /// Rooms Sample, for X: the panel closes onto the room.
    func testXGoesBackToTheRoom() {
        let store = SampleRoomStore(state: "after-room-settings")
        store.actions.showRoom()
        store.actions.chooseBackground()
        XCTAssertEqual(store.page, .roomSettings)
        XCTAssertEqual(store.current?.setupAsk, .you)
        store.actions.setup.tookAsk()
        XCTAssertNil(store.current?.setupAsk)
        store.actions.showRoom()
        XCTAssertEqual(store.page, .room)
    }
}
