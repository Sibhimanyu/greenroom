import XCTest

/// A room's own link: the name rule the pages also keep, and the service's names kept with their rooms.
final class RoomLinkNameTests: XCTestCase {
    func testTheSharedCases() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("server/questions/test/room-names.json")
        let shared = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let cases = try XCTUnwrap(shared["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 10)
        for one in cases {
            let text = one["text"] as? String ?? ""
            XCTAssertEqual(RoomLinkName.typed(text), one["typed"] as? String, text)
            XCTAssertEqual(RoomLinkName.clean(text), one["name"] as? String, text)
            XCTAssertEqual(RoomLinkName.problem(RoomLinkName.clean(text)), one["why"] as? String, text)
        }
    }
}

/// A made-up names service.
private final class FakeNames: RoomCardService {
    var names: [[String: Any]] = []
    var owners: Set<String> = []
    var down = false
    var sent: [String] = []

    func call(_ path: String, method: String, body: Data?, token: String) async -> (status: Int, data: Data) {
        sent.append("\(method) \(path)")
        let o = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        func answer(_ status: Int, _ body: [String: Any]) -> (Int, Data) {
            (status, (try? JSONSerialization.data(withJSONObject: body)) ?? Data())
        }
        if down { return answer(503, ["error": "not_ready", "retryMs": 60000]) }
        let name = o["name"] as? String ?? "", room = o["room"] as? String ?? ""
        switch (method, path) {
        case ("GET", _): return answer(200, ["base": "https://greenroom.onslate.in/", "names": names])
        case (_, "/api/rooms/names/check"):
            return owners.contains(name) ? answer(200, ["free": false, "why": "taken", "offers": ["ada-\(name)"]])
                                         : answer(200, ["free": true, "offers": []])
        case (_, "/api/rooms/names/remove"):
            names.removeAll { $0["name"] as? String == name }
            return answer(200, ["ok": true])
        default:
            for i in names.indices where names[i]["room"] as? String == room { names[i]["current"] = false }
            names.append(["name": name, "room": room, "current": true])
            return answer(200, ["name": name, "room": room, "current": true])
        }
    }
}

@MainActor final class RoomNameLinkTests: XCTestCase {
    private var folder: URL!
    /// The presses hold their engine weakly.
    private var held: [AnyObject] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func made() throws -> (RoomNameLink, RoomVisit, FakeNames, UUID) {
        let engine = CardEngine()
        held.append(engine)
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: folder, firstName: "First room"))
        let id = UUID()
        XCTAssertTrue(visit.library.add(id: id, name: "Book Reading"))
        let setup = RoomSetupPresses(engine: engine, visit: visit, list: RoomListPresses(engine: engine, visit: visit))
        held.append(setup)
        let changer = setup.changer
        let service = FakeNames()
        let link = RoomNameLink(visit: visit, changer: changer, service: service,
                                signIn: { RoomCardSignIn(account: "1", token: "t") }, signedOut: { false })
        link.pause = {}
        return (link, visit, service, id)
    }

    func testTakenIsOfferedThenCreatedKeptAndRemoved() async throws {
        let (link, visit, service, id) = try made()
        service.owners = ["book-reading"]
        link.appeared(id)
        await link.task?.value
        await link.task?.value
        XCTAssertEqual(link.page(id)?.show,
                       .choosing(draft: "book-reading", .not("Taken", offers: ["ada-book-reading"])))
        XCTAssertNil(visit.library.room(id)?.simpleLink, "an offer is never applied by itself")

        link.typed(id, "ada-book-reading")
        await link.task?.value
        link.create(id)
        await link.task?.value
        XCTAssertEqual(visit.library.room(id)?.ownLink, "https://greenroom.onslate.in/ada-book-reading")
        XCTAssertEqual(link.page(id)?.show, .made(url: "https://greenroom.onslate.in/ada-book-reading"))

        link.change(id)
        link.typed(id, "second name")
        await link.task?.value
        link.create(id)
        await link.task?.value
        XCTAssertEqual(link.page(id)?.older, ["ada-book-reading"])

        // Unreachable: what the room has stays.
        service.down = true
        await link.refresh()
        link.remove(id, "second-name")
        await link.task?.value
        XCTAssertEqual(visit.library.room(id)?.simpleLink?.name, "second-name")

        service.down = false
        link.remove(id, "second-name")
        await link.task?.value
        XCTAssertNil(visit.library.room(id)?.simpleLink)
    }

    func testACopyOfTheRoomAndItsCardDoNotCarryTheName() throws {
        let (_, visit, _, id) = try made()
        visit.library.update(id) { $0.simpleLink = RoomSimpleLink(name: "zz-marker", url: "https://x/zz-marker") }
        let room = try XCTUnwrap(visit.library.room(id))
        let card = RoomWebCard.make(room)
        XCTAssertFalse(String(describing: card).contains("zz-marker"))
        visit.library.duplicate(id)
        XCTAssertEqual(visit.library.rooms.filter { $0.simpleLink != nil }.count, 1)
    }
}
