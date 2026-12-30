import XCTest

/// A room letting go into its card: which way it goes, where it lands, and closing around it.
@MainActor final class RoomEndingTests: XCTestCase {
    private let room = UUID()
    private let window = CGSize(width: 1200, height: 800)

    func testTheStillMovesAtThePress() {
        var ending = RoomEnding()
        XCTAssertTrue(ending.press(room, seen: true))
        XCTAssertEqual(ending.phase, .moving)
        XCTAssertFalse(ending.left(), "already on its way")
    }

    func testAWindowNobodySeesHasNoStill() {
        var ending = RoomEnding()
        XCTAssertFalse(ending.press(room, seen: false))
        XCTAssertFalse(ending.ending(room, seen: false))
        XCTAssertFalse(ending.isUp)
    }

    func testPressedTwiceAndARoomOpenedWhileItMoves() {
        var ending = RoomEnding()
        _ = ending.press(room, seen: true)
        XCTAssertFalse(ending.press(room, seen: true))
        ending.over()
        XCTAssertTrue(ending.press(UUID(), seen: true))
    }

    func testARoomThatGoesByItself() {
        var ending = RoomEnding()
        XCTAssertTrue(ending.ending(room, seen: true))
        XCTAssertEqual(ending.phase, .waiting)
        XCTAssertTrue(ending.left())
        XCTAssertFalse(ending.left())
    }

    private func landing(reduce: Bool = false, card: CGRect?, hero: CGRect? = nil, isHero: Bool = false)
        -> RoomEndingRules.Landing {
        RoomEndingRules.landing(reduceMotion: reduce, card: card, hero: hero, heroIsRoom: isHero, window: window,
                                titleBar: 68)
    }

    func testWhereItLands() {
        let card = CGRect(x: 40, y: 500, width: 260, height: 160), hero = CGRect(x: 40, y: 80, width: 640, height: 300)
        XCTAssertEqual(landing(card: card, hero: hero, isHero: true), .card(card))
        XCTAssertEqual(landing(card: nil, hero: hero, isHero: true), .card(hero))
        XCTAssertEqual(landing(card: nil, hero: hero), .shrink)
        // Scrolled off.
        XCTAssertEqual(landing(card: card.offsetBy(dx: 0, dy: 600)), .shrink)
        XCTAssertEqual(landing(reduce: true, card: card), .fade)
        XCTAssertEqual(RoomEndingRules.flipped(card, in: 800), CGRect(x: 40, y: 140, width: 260, height: 160))
    }

    // MARK: Closing around it

    private func openWorld() throws -> RoomWorld {
        let world = try RoomWorld()
        let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
        XCTAssertTrue(world.visit.open(id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
        world.engine.roomFacts.isLive = true
        world.engine.roomFacts.isSettled = true
        world.beat.run()
        return world
    }

    func testTheStillIsTakenWhileTheRoomIsThereAndTheRoomGoesInTheSamePress() throws {
        let world = try openWorld()
        defer { world.remove() }
        var taken: [UUID?] = []
        world.closer.ending = { _ in taken.append(world.visit.openID) }
        world.closer.close()
        world.closer.close()
        XCTAssertEqual(taken.count, 1)
        XCTAssertNotNil(taken.first ?? nil)
        XCTAssertNil(world.visit.openID)
    }

    func testAWindowThatIsGoingHasNoStill() throws {
        let world = try openWorld()
        defer { world.remove() }
        var stills = 0
        world.closer.ending = { _ in stills += 1 }
        world.choice = .end
        XCTAssertTrue(world.closer.mayCloseWindow())
        world.closer.windowClosed()
        XCTAssertEqual(stills, 0)
    }
}
