//
//  RoomPersonalTests.swift
//
//  Everybody's own room: lists from before there was one (made-up old files, damaged and empty ones too), what can
//  and can't be done to it, and two Macs agreeing on one. Each test has a folder of its own.
//

import XCTest

let ownRoomName = "Maya\u{2019}s room"

/// A folder with whatever old files a test writes into it.
struct OwnShelf {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-own-\(UUID().uuidString)")
    var file: URL { folder.appendingPathComponent(RoomLibrary.fileName) }
    var backup: URL { folder.appendingPathComponent(RoomLibrary.backupName) }

    init() { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    func write(_ text: String, to url: URL? = nil) { try! Data(text.utf8).write(to: url ?? file) }
    func library() -> RoomLibrary { RoomLibrary(folder: folder, firstName: ownRoomName) }
    var bytes: Data { (try? Data(contentsOf: file)) ?? Data() }

    /// As an earlier build writes it: no `personal` anywhere.
    func old(_ rooms: [SavedRoom], deleted: [SavedRoom] = []) {
        func json<T: Encodable>(_ value: T) -> String { String(decoding: try! JSONEncoder().encode(value), as: UTF8.self) }
        let plain = rooms.map { room -> SavedRoom in var r = room; r.personal = nil; return r }
        let gone = deleted.map { RoomLibrary.DeletedRoom(room: $0, at: Date()) }
        write("{\"version\":1,\"rooms\":\(json(plain)),\"deleted\":\(json(gone))}")
    }
}

func usedRoom(_ name: String) -> SavedRoom {
    var room = SavedRoom(name: name)
    room.lastUsed = Date(timeIntervalSince1970: 1_700_000_000)
    room.sessionIDs = ["2026-01-01 Talk"]
    room.questionsOn = true
    return room
}

@MainActor final class OwnRoomMac {
    let shelf = OwnShelf()
    let engine = CardEngine()
    let service: FakeCards
    var visit: RoomVisit!
    var presses: RoomListPresses!
    var setup: RoomSetupPresses!
    var link: RoomCardLink!
    var who = RoomCardSignIn(account: "a", token: "a")
    var asked: [(question: RoomDeleteQuestion, yes: () -> Void)] = []

    init(service: FakeCards? = nil, old: [SavedRoom]? = nil) {
        self.service = service ?? FakeCards()
        if let old { shelf.old(old) }
        start()
    }

    func start() {
        visit = RoomVisit(engine: engine, library: shelf.library())
        presses = RoomListPresses(engine: engine, visit: visit)
        presses.ask = { [unowned self] in asked.append(($0, $1)) }
        setup = RoomSetupPresses(engine: engine, visit: visit, list: presses)
        link = RoomCardLink(visit: visit, changer: setup.changer, service: service, signIn: { [unowned self] in who })
    }

    var rooms: [SavedRoom] { visit.library.rooms }
    var own: SavedRoom { visit.library.personal! }
    var actions: RoomActions { var a = RoomActions(); presses.wire(&a); return a }
    var onWeb: [String: FakeCards.Row] { service.rows["a"]?.filter { !$0.value.deleted } ?? [:] }
    var webOwn: [String] { onWeb.filter { $0.value.card.fields["personal"] == .bool(true) }.map(\.key) }
}

@MainActor final class RoomPersonalTests: XCTestCase {

    private func assertOneOwn(_ library: RoomLibrary, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(library.rooms.filter(\.isPersonal).count, 1, file: file, line: line)
    }

    // MARK: Old lists

    func testANewInstallHasItsOwnRoomAndKeepsIt() {
        let shelf = OwnShelf()
        let first = shelf.library()
        XCTAssertEqual(first.rooms.map(\.name), [ownRoomName])
        assertOneOwn(first)
        XCTAssertEqual(shelf.library().rooms.map(\.id), first.rooms.map(\.id))
        XCTAssertEqual(shelf.library().personal?.id, first.personal?.id)
    }

    func testTheUnusedFirstRoomBecomesIt() {
        for name in [ownRoomName, "My room"] {
            let shelf = OwnShelf()
            let room = SavedRoom(name: name)
            shelf.old([usedRoom("Hall"), room])
            let library = shelf.library()
            XCTAssertEqual(library.personal?.id, room.id, name)
            XCTAssertEqual(library.rooms.count, 2, name)
            XCTAssertEqual(shelf.library().personal?.id, room.id, name)
        }
    }

    func testARoomWithAFirstRoomsNameBecomesItEvenWhenUsed() {
        for name in [ownRoomName, "My room"] {
            let shelf = OwnShelf()
            let room = usedRoom(name)
            shelf.old([usedRoom("Hall"), room])
            let library = shelf.library()
            assertOneOwn(library)
            XCTAssertEqual(library.personal?.id, room.id, name)
            XCTAssertEqual(library.rooms.count, 2, "no second room of that name")
            XCTAssertEqual(shelf.library().personal?.id, room.id, name)
        }
    }

    func testOfSeveralTheMostRecentlyUsed() {
        let shelf = OwnShelf()
        var older = usedRoom(ownRoomName), newer = usedRoom("My room")
        older.lastUsed = Date(timeIntervalSince1970: 1_600_000_000)
        newer.lastUsed = Date(timeIntervalSince1970: 1_700_000_000)
        shelf.old([SavedRoom(name: ownRoomName), older, newer])
        XCTAssertEqual(shelf.library().personal?.id, newer.id)
        XCTAssertEqual(shelf.library().rooms.count, 3)
    }

    func testARoomOfAnotherNameIsNeverMadeIt() {
        let lists = [[usedRoom("Hall"), usedRoom("Book Reading")], [SavedRoom(name: "Friday demo")]]
        for list in lists {
            let shelf = OwnShelf()
            shelf.old(list)
            let library = shelf.library()
            assertOneOwn(library)
            XCTAssertEqual(library.rooms.count, list.count + 1)
            XCTAssertEqual(library.personal?.name, ownRoomName)
            XCTAssertEqual(Array(library.rooms.dropLast()).map(\.id), list.map(\.id))
            XCTAssertEqual(library.rooms.dropLast().map(\.questionsOn), list.map(\.questionsOn))
            let again = shelf.library()
            XCTAssertEqual(again.rooms.map(\.id), library.rooms.map(\.id), "read again, the same")
        }
    }

    func testADeletedRoomIsNotBroughtBackForIt() {
        let shelf = OwnShelf()
        let gone = SavedRoom(name: ownRoomName)
        shelf.old([usedRoom("Hall")], deleted: [gone])
        let library = shelf.library()
        XCTAssertNotEqual(library.personal?.id, gone.id)
        XCTAssertEqual(library.deleted.map(\.room.id), [gone.id])
    }

    func testEmptyFiles() {
        for text in ["", "{\"version\":1,\"rooms\":[]}", "{}", "not json"] {
            let shelf = OwnShelf()
            shelf.write(text)
            var library = shelf.library()
            XCTAssertEqual(library.rooms.map(\.name), [ownRoomName], text)
            assertOneOwn(library)
            library.add(name: "Next")
            XCTAssertEqual(shelf.library().rooms.map(\.name), [ownRoomName, "Next"], text)
            let kept = (try? FileManager.default.contentsOfDirectory(atPath: shelf.folder.path))?
                .filter { $0.hasPrefix(RoomLibrary.asidePrefix) } ?? []
            if text == "not json" || text == "{}" {
                XCTAssertEqual(kept.count, 1, "what could not be read is kept: \(text)")
            }
        }
    }

    func testADamagedFileWithABackupKeepsItsRooms() {
        let shelf = OwnShelf()
        let hall = usedRoom("Hall")
        shelf.old([hall])
        try! FileManager.default.moveItem(at: shelf.file, to: shelf.backup)
        shelf.write("{\"rooms\": [")
        let library = shelf.library()
        XCTAssertNotNil(library.room(hall.id))
        assertOneOwn(library)
        XCTAssertEqual(shelf.bytes, Data("{\"rooms\": [".utf8), "not written until something changes")
    }

    func testAFileWithOneRoomItCannotReadIsNotRewrittenAtTheStart() {
        let shelf = OwnShelf()
        let text = "{\"version\":1,\"rooms\":[{\"id\":\"11111111-1111-1111-1111-111111111111\",\"name\":\"Hall\"},{\"name\":\"no id\"}]}"
        shelf.write(text)
        let library = shelf.library()
        XCTAssertEqual(library.rooms.filter { !$0.isPersonal }.map(\.name), ["Hall"])
        assertOneOwn(library)
        XCTAssertEqual(shelf.bytes, Data(text.utf8))
    }

    func testAnEarlierBuildThatDropsTheMarkOrDeletesIt() {
        let shelf = OwnShelf()
        var library = shelf.library()
        let id = library.personal!.id
        library.update(id) { $0.lastUsed = Date(); $0.questionsOn = true }
        // It writes the list without the mark.
        shelf.old(library.rooms)
        XCTAssertEqual(shelf.library().personal?.id, id)
        XCTAssertEqual(shelf.library().rooms.count, 1)
        // And deletes it: it comes back as it was.
        shelf.old([usedRoom("Hall")], deleted: library.rooms.map { var r = $0; r.personal = nil; return r })
        let back = shelf.library()
        XCTAssertEqual(back.personal?.id, id)
        XCTAssertTrue(back.personal?.questionsOn == true)
        XCTAssertTrue(back.deleted.isEmpty)
        XCTAssertEqual(back.rooms.count, 2)
    }

    // MARK: What is done to it

    func testItIsNeverDeletedAndTheLastOrdinaryRoomLeavesNothingNew() {
        let shelf = OwnShelf()
        var library = shelf.library()
        let own = library.personal!.id
        let hall = library.add(name: "Hall").id
        library.delete(own)
        XCTAssertNotNil(library.room(own))
        XCTAssertTrue(library.deleted.isEmpty)
        library.delete(hall)
        XCTAssertEqual(library.rooms.map(\.id), [own])
    }

    func testACopyIsAnOrdinaryRoom() {
        var library = OwnShelf().library()
        let copy = library.duplicate(library.personal!.id)!
        XCTAssertFalse(copy.isPersonal)
        assertOneOwn(library)
    }

    func testStartOverKeepsWhatItIs() {
        var library = OwnShelf().library()
        let id = library.personal!.id
        let meeting = RoomGuestLink(meetingID: 1, passcode: "p", joinURL: "https://x.test", account: "a", name: "n")
        library.update(id) {
            $0.name = "Playground"
            $0.questionsOn = true
            $0.recordOnOpen = true
            $0.cameraUID = "cam"
            $0.setup = RoomSetup()
            $0.setup?.alwaysIncludeMe.toggle()
            $0.guestLink = meeting
            $0.sessionIDs = ["a take"]
            $0.opened(at: Date())
        }
        library.startOver(id)
        let room = library.personal!
        XCTAssertEqual(room.id, id)
        XCTAssertEqual(room.name, "Playground")
        XCTAssertEqual(room.guestLink, meeting)
        XCTAssertEqual(room.sessionIDs, ["a take"])
        XCTAssertNotNil(room.lastUsed)
        XCTAssertFalse(room.questionsOn)
        XCTAssertFalse(room.recordOnOpen)
        XCTAssertNil(room.cameraUID)
        XCTAssertEqual(room.setup, RoomSetup())
    }

    func testDeletingAsksNothingAndStartingOverAsksFirst() {
        let mac = OwnRoomMac()
        let own = mac.own.id
        mac.visit.library.update(own) { $0.questionsOn = true }
        mac.actions.deleteRoom(own)
        XCTAssertTrue(mac.asked.isEmpty)
        mac.actions.startOverRoom(own)
        XCTAssertEqual(mac.asked.last?.question.title, "Start over with \(ownRoomName)?")
        XCTAssertEqual(mac.asked.last?.question.text,
                       "Its settings go back to how they were at the start. Recordings stay.")
        XCTAssertTrue(mac.own.questionsOn, "nothing before the answer")
        mac.asked.last?.yes()
        XCTAssertFalse(mac.own.questionsOn)
        // An ordinary room is not started over.
        let hall = mac.visit.library.add(name: "Hall").id
        mac.actions.startOverRoom(hall)
        XCTAssertEqual(mac.asked.count, 1)
    }

    func testTheListHasItFirst() {
        let mac = OwnRoomMac(old: [usedRoom("Hall"), usedRoom("Book Reading")])
        let list = mac.visit.library.list
        XCTAssertEqual(list.cards.first?.id, mac.own.id)
        XCTAssertEqual(list.cards.first?.line, "Your own room")
        XCTAssertNotEqual(list.next.room.id, mac.own.id, "the big picture is the room last used")
        XCTAssertEqual(OwnShelf().library().list.next.setUp, "Ready when you are.")
        let none = OwnRoomMac(old: [SavedRoom(name: "Hall")])
        XCTAssertEqual(none.visit.library.list.next.room.id, none.own.id, "none used: your own")
    }

    // MARK: Two Macs and the web

    func testTheCardSaysItAndOnlyIt() {
        var room = SavedRoom(name: "R")
        XCTAssertNil(RoomWebCard.make(room).fields["personal"])
        room.personal = true
        XCTAssertEqual(RoomWebCard.make(room).fields["personal"], .bool(true))
    }

    func testANewMacTakesTheWebsInPlaceOfItsUnusedOne() async {
        let first = OwnRoomMac()
        first.visit.library.update(first.own.id) { $0.questionsOn = true }
        await first.link.run()
        let second = OwnRoomMac(service: first.service)
        let made = second.own.id
        await second.link.run()
        XCTAssertEqual(second.own.id, first.own.id)
        XCTAssertTrue(second.own.questionsOn)
        XCTAssertNil(second.visit.library.room(made))
        XCTAssertTrue(second.visit.library.deleted.isEmpty)
        XCTAssertEqual(second.rooms.count, 1)
        XCTAssertEqual(first.webOwn, [first.own.id.uuidString])
        XCTAssertEqual(second.onWeb.count, 1)
        second.start()
        await second.link.run()
        XCTAssertEqual(second.own.id, first.own.id)
    }

    func testBothUsedTheWebsStaysAndNothingIsLost() async {
        let first = OwnRoomMac()
        first.visit.library.update(first.own.id) { $0.opened(at: Date()) }
        await first.link.run()
        let second = OwnRoomMac(service: first.service)
        let mine = second.own.id
        second.visit.library.update(mine) { $0.opened(at: Date()); $0.sessionIDs = ["a take"] }
        await second.link.run()
        XCTAssertEqual(second.own.id, first.own.id)
        XCTAssertEqual(second.visit.library.room(mine)?.sessionIDs, ["a take"])
        XCTAssertEqual(second.visit.library.room(mine)?.isPersonal, false)
        XCTAssertEqual(second.rooms.count, 2)
        await second.link.run()
        await first.link.run()
        XCTAssertEqual(second.webOwn, [first.own.id.uuidString])
        XCTAssertEqual(first.own.id, second.own.id)
        XCTAssertEqual(first.rooms.count, 2)
    }

    func testAnUnusedOneAlreadyOnTheWebStaysAsAnOrdinaryRoom() async {
        let service = FakeCards()
        let first = OwnRoomMac(service: service)
        let second = OwnRoomMac(service: service)
        let mine = second.own.id
        // The second had sent its room before the web knew of own rooms.
        second.who = RoomCardSignIn(account: "a", token: "a")
        await second.link.run()
        service.rows["a"]?[mine.uuidString]?.card.fields["personal"] = nil
        await first.link.run()
        await second.link.run()
        XCTAssertEqual(second.own.id, first.own.id)
        XCTAssertNotNil(second.visit.library.room(mine), "it may be in use on another Mac")
        XCTAssertEqual(second.webOwn, [first.own.id.uuidString])
    }

    func testOneAnEarlierMacDeletedIsBroughtBack() async {
        let mac = OwnRoomMac()
        let id = mac.own.id
        await mac.link.run()
        // Only the web still knows it was the own room: the earlier build wrote neither the mark nor the id.
        var gone = mac.own
        gone.personal = nil
        mac.shelf.old([usedRoom("Hall")], deleted: [gone])
        try? FileManager.default.removeItem(at: mac.shelf.folder.appendingPathComponent(RoomPersonal.fileName))
        mac.start()
        XCTAssertNotEqual(mac.own.id, id)
        await mac.link.run()
        XCTAssertEqual(mac.own.id, id)
        XCTAssertEqual(mac.rooms.count, 2, "the stand-in made at the start is gone")
        await mac.link.run()
        XCTAssertEqual(mac.webOwn, [id.uuidString])
    }

    func testAnotherAccountLeavesThisMacsOwnRoom() async {
        let service = FakeCards()
        let mac = OwnRoomMac(service: service)
        let id = mac.own.id
        await mac.link.run()
        var theirs = RoomWebCard(name: "Ben\u{2019}s room")
        theirs.fields["personal"] = .bool(true)
        service.rows["b"] = [UUID().uuidString: .init(card: theirs)]
        mac.who = RoomCardSignIn(account: "b", token: "b")
        await mac.link.run()
        XCTAssertEqual(mac.own.id, id)
        XCTAssertEqual(mac.rooms.count, 2)
    }
}
