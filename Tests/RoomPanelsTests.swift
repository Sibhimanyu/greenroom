import XCTest

/// Panels, cards and questions over the stand-ins; the random walks press them in every order.
@MainActor final class RoomPanelsTests: XCTestCase {
    private var world: RoomWorld!

    override func setUp() async throws {
        world = try RoomWorld()
        let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
        XCTAssertTrue(world.visit.open(id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
        world.engine.roomFacts.isLive = true
        world.engine.roomFacts.isSettled = true
        world.beat.run()
    }

    override func tearDown() async throws { world.remove() }

    func testAPersonsCardDoesNotComeBackForWhoeverTakesTheirPlace() {
        world.engine.roomLaptopAsked = true
        world.line.join(1, "Maya")
        world.beat.run()
        world.actions.openPerson("laptop:1")
        XCTAssertEqual(world.current?.openPerson?.name, "Maya")
        world.line.leave(1)
        world.beat.run()
        world.line.join(1, "Ravi")
        world.beat.run()
        XCTAssertNil(world.current?.openPerson)
        XCTAssertEqual(world.current?.card, .people, "the list it was opened from stays")
    }
}
