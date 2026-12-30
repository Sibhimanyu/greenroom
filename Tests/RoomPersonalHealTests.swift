//
//  RoomPersonalHealTests.swift
//
//  Two rooms of one name, as the first real run left them: the used one becomes your own, the spare goes, here and
//  on the web, on one Mac and on two. Made-up rooms, each test in a folder of its own.
//

import XCTest

extension OwnShelf {
    /// The list as this build writes it.
    func rooms(_ rooms: [SavedRoom]) {
        let json = String(decoding: try! JSONEncoder().encode(rooms), as: UTF8.self)
        write("{\"version\":1,\"rooms\":\(json)}")
    }
}

/// The second room as the first run made it: untouched but for the Mac\u{2019}s old "include me".
private func spareRoom() -> SavedRoom {
    var room = SavedRoom(name: ownRoomName)
    room.personal = true
    room.setup = RoomSetup()
    room.setup?.alwaysIncludeMe = true
    return room
}

@MainActor final class RoomPersonalHealTests: XCTestCase {

    /// `mac` had only the spare, sent it, and now holds what the first run left.
    private func double(_ mac: OwnRoomMac) -> (real: UUID, spare: UUID) {
        let real = usedRoom(ownRoomName), spare = mac.own
        mac.shelf.rooms([real, spare])
        mac.start()
        return (real.id, spare.id)
    }

    private func assertHealed(_ mac: OwnRoomMac, _ ids: (real: UUID, spare: UUID), line: UInt = #line) {
        XCTAssertEqual(mac.rooms.map(\.id), [ids.real], line: line)
        XCTAssertEqual(mac.visit.library.personal?.id, ids.real, line: line)
        XCTAssertTrue(mac.visit.library.deleted.isEmpty, "nothing in Recently deleted", line: line)
    }

    func testAtTheStartTheUsedOneBecomesItAndTheSpareGoes() throws {
        let shelf = OwnShelf()
        var real = usedRoom(ownRoomName)
        real.guestLink = nil
        let spare = spareRoom()
        shelf.rooms([real, spare])
        let library = shelf.library()
        XCTAssertEqual(library.rooms.map(\.id), [real.id])
        XCTAssertEqual(library.rooms.first?.sessionIDs, real.sessionIDs)
        XCTAssertEqual(library.personal?.id, real.id)
        XCTAssertTrue(library.deleted.isEmpty)
        XCTAssertEqual(library.doubles, [spare.id])
        let again = shelf.library()
        XCTAssertEqual(again.rooms.map(\.id), [real.id])
        XCTAssertEqual(again.personal?.id, real.id)
        XCTAssertTrue(String(decoding: try Data(contentsOf: shelf.backup), as: UTF8.self).contains(spare.id.uuidString),
                      "the list as it was is kept")
    }

    func testWhatIsNeverRemoved() {
        var chosen = spareRoom()
        chosen.questionsOn.toggle()
        var opened = spareRoom()
        opened.openedAt = [Date()]
        var renamed = spareRoom()
        renamed.name = "Studio"
        var other = usedRoom("Hall")
        other.personal = nil
        let lists: [[SavedRoom]] = [
            [usedRoom(ownRoomName), chosen], [usedRoom(ownRoomName), opened], [usedRoom(ownRoomName), renamed],
            [other, spareRoom()], [SavedRoom(name: ownRoomName), spareRoom()],
        ]
        for list in lists {
            let shelf = OwnShelf()
            shelf.rooms(list)
            let library = shelf.library()
            XCTAssertEqual(library.rooms.map(\.id), list.map(\.id))
            XCTAssertEqual(library.personal?.id, list[1].id)
            XCTAssertTrue(library.doubles.isEmpty)
        }
    }

    func testOneWithAPictureStays() throws {
        let shelf = OwnShelf()
        let spare = spareRoom()
        shelf.rooms([usedRoom(ownRoomName), spare])
        let folder = RoomPictureStore(appData: shelf.folder).folder.appendingPathComponent(spare.id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhWpXmQAAAABJRU5ErkJggg=="
        try Data(base64Encoded: png)!.write(to: folder.appendingPathComponent("a.png"))
        XCTAssertEqual(shelf.library().rooms.count, 2)
    }

    func testDamagedAndEmptyFilesAreNotHealedIntoLoss() {
        let shelf = OwnShelf()
        shelf.rooms([usedRoom(ownRoomName), spareRoom()])
        let good = shelf.bytes
        try? good.write(to: shelf.backup)
        for text in ["", "{}", "not json", "{\"version\":1,\"rooms\":[]}"] {
            shelf.write(text)
            try? good.write(to: shelf.backup)
            let library = shelf.library()
            XCTAssertNotNil(library.personal, text)
            XCTAssertFalse(library.rooms.isEmpty, text)
        }
    }

    func testTheSparesCardGoesFromTheWeb() async {
        let mac = OwnRoomMac()
        await mac.link.run()
        let ids = double(mac)
        XCTAssertEqual(mac.webOwn, [ids.spare.uuidString])
        await mac.link.run()
        await mac.link.run()
        assertHealed(mac, ids)
        XCTAssertEqual(mac.service.rows["a"]?[ids.spare.uuidString]?.deleted, true)
        XCTAssertEqual(Array(mac.onWeb.keys), [ids.real.uuidString])
        XCTAssertEqual(mac.webOwn, [ids.real.uuidString])
    }

    func testWithTheNetworkDownItGoesLater() async {
        let mac = OwnRoomMac()
        await mac.link.run()
        let ids = double(mac)
        mac.service.fail = (0, Data())
        await mac.link.run()
        XCTAssertEqual(mac.service.rows["a"]?[ids.spare.uuidString]?.deleted, false)
        mac.service.fail = nil
        mac.start()
        await mac.link.run()
        assertHealed(mac, ids)
        XCTAssertEqual(mac.service.rows["a"]?[ids.spare.uuidString]?.deleted, true)
    }

    func testACardThatArrivesLaterGoesToo() async {
        let mac = OwnRoomMac()
        let spare = spareRoom()
        let ids = (real: usedRoom(ownRoomName), spare: spare.id)
        mac.shelf.rooms([ids.real, spare])
        mac.start()
        await mac.link.run()
        mac.service.web("a", ids.spare) { $0 = RoomWebCard.make(spare) }
        await mac.link.run()
        assertHealed(mac, (ids.real.id, ids.spare))
        XCTAssertEqual(mac.service.rows["a"]?[ids.spare.uuidString]?.deleted, true)
    }

    func testTheOtherMacLosesTheSpareWithoutATrace() async {
        let service = FakeCards()
        let first = OwnRoomMac(service: service)
        await first.link.run()
        let second = OwnRoomMac(service: service)
        await second.link.run()
        XCTAssertEqual(second.own.id, first.own.id)
        let ids = double(first)
        await first.link.run()
        await second.link.run()
        await second.link.run()
        assertHealed(second, ids)
        await first.link.run()
        assertHealed(first, ids)
        XCTAssertEqual(Array(first.onWeb.keys), [ids.real.uuidString])
        second.start()
        await second.link.run()
        assertHealed(second, ids)
        XCTAssertEqual(Array(second.onWeb.keys), [ids.real.uuidString], "it does not come back")
    }

    func testOneUsedOnTheOtherMacStaysThereAsAnOrdinaryRoom() async {
        let service = FakeCards()
        let first = OwnRoomMac(service: service)
        await first.link.run()
        let second = OwnRoomMac(service: service)
        await second.link.run()
        let ids = double(first)
        second.visit.library.update(ids.spare) { $0.opened(at: Date()); $0.sessionIDs = ["a take"] }
        await first.link.run()
        for _ in 0..<3 { await second.link.run() }
        XCTAssertEqual(second.visit.library.room(ids.spare)?.sessionIDs, ["a take"])
        XCTAssertEqual(second.visit.library.room(ids.spare)?.isPersonal, false)
        XCTAssertEqual(second.visit.library.personal?.id, ids.real)
        XCTAssertTrue(second.visit.library.deleted.isEmpty)
        XCTAssertEqual(Array(second.onWeb.keys), [ids.real.uuidString])
    }

    func testAUsedOneFromAnotherMacBecomesTheOwnOfBoth() async {
        let first = OwnRoomMac()
        await first.link.run()
        let spare = first.own.id
        let second = OwnRoomMac(service: first.service)
        let used = second.own.id
        second.visit.library.update(used) { $0.opened(at: Date()) }
        for mac in [second, first, second, first] { await mac.link.run() }
        for mac in [first, second] {
            XCTAssertEqual(mac.rooms.map(\.id), [used])
            XCTAssertEqual(mac.visit.library.personal?.id, used)
            XCTAssertTrue(mac.visit.library.deleted.isEmpty)
        }
        XCTAssertEqual(first.service.rows["a"]?[spare.uuidString]?.deleted, true)
        XCTAssertEqual(first.webOwn, [used.uuidString])
    }

    func testOneChangedElsewhereKeepsItsCard() async {
        let mac = OwnRoomMac()
        await mac.link.run()
        let spare = mac.own.id
        mac.service.web("a", spare) { $0.fields["countdown"] = .int(7) }
        let ids = double(mac)
        await mac.link.run()
        await mac.link.run()
        XCTAssertEqual(mac.visit.library.room(spare)?.setup?.countdown, 7)
        XCTAssertEqual(mac.visit.library.room(spare)?.isPersonal, false)
        XCTAssertEqual(mac.visit.library.personal?.id, ids.real)
        XCTAssertEqual(mac.onWeb.count, 2)
        XCTAssertEqual(mac.webOwn, [ids.real.uuidString])
    }
}
