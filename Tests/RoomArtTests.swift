import ImageIO
import XCTest

/// The picture a room keeps (day 29): given once, spread over the ten, the same on every copy, and the room's own.
final class RoomArtTests: XCTestCase {
    private var folder: URL!
    private let ten = RoomWebCard.photos

    override func setUpWithError() throws { folder = try DrawnPictures.folder() }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func library() -> RoomLibrary {
        var library = RoomLibrary(folder: folder, firstName: "First room")
        library.adoptSetups { _ in RoomSetup() }
        return library
    }

    private func art(_ rooms: [SavedRoom]) -> [String] { rooms.compactMap { $0.setup?.art } }

    private func old(_ name: String, share: Bool = false, since: TimeInterval? = nil) -> SavedRoom {
        var room = SavedRoom(name: name)
        var setup = RoomSetup()
        if share { setup.share = RoomKeptShare.switched(nil, on: true) }
        room.setup = setup
        if let since { room.lastUsed = Date(timeIntervalSince1970: since) }
        return room
    }

    // MARK: Given

    func testNewRoomsAreAlikeOnlyAfterTen() {
        var library = library()
        for n in 1..<10 { library.add(name: "Room \(n)") }
        XCTAssertEqual(Set(art(library.rooms)).count, 10)
        library.add(name: "The eleventh")
        XCTAssertEqual(art(library.rooms).filter { $0 == ten[0] }.count, 2, "of equals, the first")
    }

    func testRoomsMadeBeforeAreSpreadAndTheLongestUsedKeepsTheOldOne() {
        // All share the screen, so all showed the chalkboard.
        var rooms = [old("newest", share: true, since: 300), old("longest", share: true, since: 100),
                     old("never used", share: true)]
        var microphone = old("alone", since: 500)
        microphone.setup?.recordingLayout = .justMe
        rooms.append(microphone)
        RoomArtRules.give(&rooms)
        XCTAssertEqual(rooms[1].setup?.art, "chalkboard")
        XCTAssertEqual(rooms[3].setup?.art, "microphone", "unlike the others: kept")
        XCTAssertEqual(Set(art(rooms)).count, 4)
        let once = rooms
        RoomArtRules.give(&rooms)
        XCTAssertEqual(rooms, once, "given once")
    }

    func testATieGoesToTheRoomOpenedMoreThenTheOneMadeFirst() {
        var rooms = [old("first", share: true, since: 100), old("second", share: true, since: 100)]
        rooms[1].openedAt = [Date(timeIntervalSince1970: 100), Date(timeIntervalSince1970: 200)]
        RoomArtRules.give(&rooms)
        XCTAssertEqual(rooms[1].setup?.art, "chalkboard")
        var alike = [old("first", share: true), old("second", share: true)]
        RoomArtRules.give(&alike)
        XCTAssertEqual(alike[0].setup?.art, "chalkboard")
    }

    func testNoSettingChangesIt() {
        var library = library()
        let room = library.add(name: "Physics")
        let was = RoomWebCard.photo(of: room)
        library.keep(room.id) { $0.recordingLayout = .justMe; $0.share = RoomKeptShare.switched(nil, on: true) }
        XCTAssertEqual(RoomWebCard.photo(of: library.room(room.id)!), was)
        library.startOver(library.personal!.id)
        XCTAssertNotNil(library.personal?.setup?.art, "starting over keeps it")
    }

    // MARK: Copies of the app, copies of a room

    func testTwoCopiesReadingAnOldListGiveOneAnswer() throws {
        var first = RoomLibrary(folder: folder, firstName: "First room")
        for n in 0..<4 { first.add(name: "Room \(n)") }
        for room in first.rooms { first.keep(room.id) { $0.art = nil; $0.share = RoomKeptShare.switched(nil, on: true) } }
        var a = RoomLibrary(folder: folder, firstName: "First room"), b = RoomLibrary(folder: folder, firstName: "First room")
        a.adoptSetups { _ in RoomSetup() }
        b.adoptSetups { _ in RoomSetup() }
        XCTAssertEqual(art(a.rooms), art(b.rooms))
        XCTAssertEqual(art(RoomLibrary(folder: folder).rooms), art(a.rooms))
    }

    func testACopyOfARoomAndOneBroughtBackKeepTheirPictures() throws {
        var library = library()
        let room = library.add(name: "Physics")
        let covers = RoomPictureStore.covers(appData: folder)
        let file = try DrawnPictures.make(folder.appendingPathComponent("a.png"), 400, 300, "public.png")
        let own = try covers.keep(RoomPictureStore.prepareCover(file).get(), in: room.id).get()
        library.keep(room.id) { $0.cover = own }
        let copy = try XCTUnwrap(library.duplicate(room.id))
        XCTAssertEqual(copy.setup?.art, room.setup?.art)
        XCTAssertNotNil(library.cover(of: copy))
        library.delete(room.id)
        XCTAssertEqual(library.deletedList().first?.photo, room.setup?.art)
        XCTAssertNotNil(library.deletedList().first?.cover)
        library.restore(room.id)
        XCTAssertEqual(library.room(room.id)?.setup?.art, room.setup?.art)
        XCTAssertNotNil(library.cover(of: library.room(room.id)!))
        library.delete(room.id)
        library.deleteForGood([room.id])
        XCTAssertEqual(covers.pictures(of: room.id), [], "gone for good with the room")
    }

    func testAnOwnPictureGoneFromTheDiskShowsTheOneOfTheTen() throws {
        var library = library()
        let room = library.add(name: "Physics")
        library.keep(room.id) { $0.cover = "0123456789ab" }
        XCTAssertNil(library.cover(of: library.room(room.id)!))
        XCTAssertNil(library.covers[room.id])
        XCTAssertEqual(RoomWebCard.photo(of: library.room(room.id)!), room.setup?.art)
    }

    // MARK: The card

    func testTheCardCarriesItAndOnlyThatThereIsAnOwnOne() {
        var room = old("Physics")
        room.setup?.art = "planner"
        room.setup?.cover = "abc123"
        let card = RoomWebCard.make(room)
        XCTAssertEqual(card.fields["picture"], .string("planner"))
        XCTAssertEqual(card.fields["ownPicture"], .bool(true))
        XCTAssertFalse(String(describing: card.fields).contains("abc123"))
        // Nothing new for the room itself.
        XCTAssertFalse(RoomWebCard.changes(name: nil, fields: card.fields, in: room).contains { $0.kind == .picture })
    }

    func testAChoiceMadeElsewhereTakesThePlaceOfAnOwnPicture() {
        var room = old("Physics")
        room.setup?.art = "planner"
        room.setup?.cover = "abc123"
        func changes(_ fields: [String: RoomJSON]) -> [RoomChange] {
            RoomWebCard.changes(name: nil, fields: fields, in: room).filter { $0.kind == .picture }
        }
        XCTAssertEqual(changes(["picture": .string("lectern")]), [.picture("lectern")])
        XCTAssertEqual(changes(["ownPicture": .bool(false)]), [.picture("planner")])
        XCTAssertEqual(changes(["picture": .string("planner"), "ownPicture": .bool(false)]), [.picture("planner")])
        XCTAssertEqual(changes(["picture": .string("no-such-one")]), [])
        let made = RoomChangeRules.apply([.picture("planner")], to: room, RoomChangeFacts()).room
        XCTAssertNil(made.setup?.cover)
    }

    func testOneRoomNeverHasTwoAnswersOnTheWeb() {
        let id = UUID()
        func values(_ picture: String?) -> [String: RoomJSON] {
            var out: [String: RoomJSON] = ["name": .string("Physics")]
            out["picture"] = picture.map(RoomJSON.string)
            return out
        }
        // Both were on the web before rooms had pictures; the other Mac told it first.
        var sync = RoomCardSync()
        sync.kept[id] = RoomCardKept(account: "a", rev: 1, theirs: values(nil), mine: values(nil), changedAt: 500)
        let list = RoomCardList(cards: [RoomCardThere(id: id, values: values("lectern"), rev: 2, updated: 100)], gone: [])
        let incoming = sync.incoming(list, locals: [RoomCardLocal(id: id, values: values("planner"))], deleted: [],
                                     account: "a", now: 900)
        XCTAssertEqual(incoming, [.apply(list.cards[0], values: ["picture": .string("lectern")])])
        // A room that came without one is given one here, and that is sent.
        let bare = RoomCardThere(id: UUID(), values: values(nil), rev: 1, updated: 1)
        sync.added(bare, after: values("planner"), account: "a")
        XCTAssertEqual(sync.outgoing([RoomCardLocal(id: bare.id, values: values("planner"))], account: "a").map(\.set),
                       [["picture": .string("planner")]])
    }

    func testASharedRoomsPictureComesWithIt() {
        var library = library()
        let id = UUID()
        library.add(id: id, name: "From a friend")
        let made = RoomChangeRules.apply(RoomWebCard.changes(name: nil, fields: ["picture": .string("lectern")],
                                                            in: library.room(id)!), to: library.room(id)!, RoomChangeFacts())
        XCTAssertEqual(made.room.setup?.art, "lectern")
    }

    // MARK: A picture of your own

    func testAnOwnPictureIsItsMiddleAndNeverLargerThanACardDraws() throws {
        for (width, height, out) in [(3000, 3000, [1200, 675]), (400, 1000, [400, 225]), (320, 100, [177, 99])] {
            let file = try DrawnPictures.make(folder.appendingPathComponent("\(width).png"), width, height, "public.png")
            let made = try RoomPictureStore.prepareCover(file).get()
            let image = try XCTUnwrap(CGImageSourceCreateWithData(made.data as CFData, nil)
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            XCTAssertEqual([image.width, image.height], out, "\(width)x\(height)")
        }
    }

    func testItIsNeverOfferedBehindYouOrOnAScreen() throws {
        let room = UUID()
        let file = try DrawnPictures.make(folder.appendingPathComponent("a.png"), 400, 300, "public.png")
        _ = try RoomPictureStore.covers(appData: folder).keep(RoomPictureStore.prepareCover(file).get(), in: room).get()
        XCTAssertEqual(RoomPictureStore(appData: folder).pictures(of: room), [])
        XCTAssertTrue(RoomPictureStore(appData: folder).hasAny(room))
    }
}
