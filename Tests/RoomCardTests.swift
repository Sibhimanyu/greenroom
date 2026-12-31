//
//  RoomCardTests.swift
//
//  Rooms on the web: what a card holds and never holds, and the sync with a made-up service. The rooms are the real
//  library on a folder of their own, changed by the real `RoomChanger`.
//

import XCTest

/// The service of `rooms-cards.js`, in memory.
@MainActor final class FakeCards: RoomCardService {
    struct Row { var card: RoomWebCard; var rev = 1; var updated: Int64 = 0; var deleted = false; var shared = false }
    var rows: [String: [String: Row]] = [:]   // by token, then room
    var calls: [(path: String, body: String, token: String)] = []
    /// Said instead of the answer.
    var fail: (status: Int, data: Data)?
    var clock: Int64 = 1_000
    var during: (() -> Void)?

    func call(_ path: String, method: String, body: Data?, token: String) async -> (status: Int, data: Data) {
        calls.append((method + " " + path, body.map { String(decoding: $0, as: UTF8.self) } ?? "", token))
        during?()
        if let fail { return fail }
        let o = body.flatMap { try? JSONDecoder().decode([String: RoomJSON].self, from: $0) } ?? [:]
        let room = o["room"]?.word ?? ""
        switch path {
        case "/api/rooms/cards" where method == "GET":
            let cards = (rows[token] ?? [:]).filter { !$0.value.deleted }.map { id, row in
                RoomJSON.object(["room": .string(id), "card": RoomJSON.of(row.card)!, "rev": .int(row.rev),
                                 "updated": .int(Int(row.updated)), "shared": .bool(row.shared), "madeOn": .string("mac")])
            }
            let gone = (rows[token] ?? [:]).filter { $0.value.deleted }.map { RoomJSON.string($0.key) }
            return (200, try! JSONEncoder().encode(RoomJSON.object(["cards": .list(cards), "gone": .list(gone)])))
        case "/api/rooms/cards":
            guard case .int(let base) = o["base"], case .object(let set) = o["set"] else { return (400, Data()) }
            let had = rows[token]?[room]
            if had?.deleted == true { return (410, Data()) }
            if had == nil, base > 0 { return (404, Data()) }
            if had == nil, o["name"] == nil { return (400, Data()) }
            var sent = set
            let another = (rows[token] ?? [:]).contains { $0.key != room && !$0.value.deleted && $0.value.card.fields["personal"] == .bool(true) }
            let unmarks = o["double"]?.flag == true && sent["personal"] == .null
            if !unmarks, sent["personal"] != .bool(true) || another { sent["personal"] = nil }
            var card = had?.card ?? RoomWebCard(name: "")
            if let name = o["name"]?.word { card.name = name }
            for (key, value) in sent { card.fields[key] = value == .null ? nil : value }
            var row = had ?? Row(card: card, rev: 0)
            (row.card, row.rev, row.updated) = (card, row.rev + 1, clock)
            rows[token, default: [:]][room] = row
            return (200, Data(#"{"rev":\#(row.rev)}"#.utf8))
        case "/api/rooms/cards/delete":
            if o["off"]?.flag != true, o["double"]?.flag != true, rows[token]?[room]?.card.fields["personal"] == .bool(true) { return (409, Data()) }
            if o["off"]?.flag == true { rows[token]?[room] = nil } else { rows[token]?[room]?.deleted = true }
            return (200, Data(#"{"ok":true}"#.utf8))
        case "/api/rooms/share":
            guard rows[token]?[room] != nil else { return (404, Data()) }
            rows[token]?[room]?.shared = o["on"]?.flag == true
            return (200, Data(#"{"link":"https://example.test/rooms/get/#t\#(calls.count)"}"#.utf8))
        default: return (404, Data())
        }
    }

    /// A change made on the web.
    func web(_ token: String, _ id: UUID, at: Int64? = nil, _ change: (inout RoomWebCard) -> Void) {
        var row = rows[token]?[id.uuidString] ?? Row(card: RoomWebCard(name: "Web room"), rev: 0)
        change(&row.card)
        clock += 10
        (row.rev, row.updated) = (row.rev + 1, at ?? clock)
        rows[token, default: [:]][id.uuidString] = row
    }
}

/// Not private: `RoomChangerTests` has a sync of its own to prove.
@MainActor final class CardMac {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-cards-\(UUID().uuidString)")
    let engine = CardEngine()
    let service: FakeCards
    var visit: RoomVisit!
    var setup: RoomSetupPresses!
    var link: RoomCardLink!
    var who: RoomCardSignIn? = RoomCardSignIn(account: "a", token: "a")
    var time: Int64 = 1_000
    var uptime: TimeInterval = 1
    var published = 0

    init() {
        service = FakeCards()
        start()
    }

    /// As a launch: everything read from disk again.
    func start() {
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: folder, firstName: "First room"))
        setup = RoomSetupPresses(engine: engine, visit: visit, list: RoomListPresses(engine: engine, visit: visit))
        link = RoomCardLink(visit: visit, changer: setup.changer, service: service, signIn: { [unowned self] in who },
                            now: { [unowned self] in time }, uptime: { [unowned self] in uptime })
        link.publish = { [unowned self] in published += 1 }
    }

    var room: SavedRoom { visit.library.rooms[0] }
    var id: UUID { room.id }
    func edit(_ change: (inout SavedRoom) -> Void) { visit.library.update(id, change) }
    func there(_ id: UUID? = nil, token: String = "a") -> FakeCards.Row? { service.rows[token]?[(id ?? self.id).uuidString] }
    var posts: [(path: String, body: String, token: String)] { service.calls.filter { $0.path == "POST /api/rooms/cards" } }
}

@MainActor final class CardEngine: FakeRoom, RoomSetupEngine, RoomListEngine {
    var extraMicUIDs: [String] = []
    var ownBackgroundPicture: String? { nil }
    func takeRoomLayouts(_ layouts: [RoomOwnLayout]) {}
    func chooseRoomBackground(_ background: RoomBackground) {}
    func chooseRoomCamera(_ uid: String) {}
    func useSettingsCamera() {}
    func chooseRoomMic(_ uid: String) {}
    func useSettingsMic() {}
    func chooseRoomSpeaker(_ uid: String) {}
    func useSettingsSpeaker() {}
    func chooseRoomExtraMics(_ uids: [String]) {}
    func nameRoomSession(_ name: String) {}
    func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool { false }
}

@MainActor final class RoomCardTests: XCTestCase {

    // MARK: The minute

    func testTheMinuteWaitsWhileUnseenAndCatchesUpOnce() {
        var beat = RoomCardMinute()
        XCTAssertTrue(beat.tick(onList: true, seen: true))
        XCTAssertFalse(beat.shown(onList: true, seen: true))
        XCTAssertFalse(beat.tick(onList: true, seen: false))
        XCTAssertFalse(beat.shown(onList: true, seen: false))
        XCTAssertTrue(beat.shown(onList: true, seen: true))
        XCTAssertFalse(beat.shown(onList: true, seen: true))
        XCTAssertFalse(beat.tick(onList: false, seen: false))
        XCTAssertFalse(beat.shown(onList: false, seen: true))
    }

    // MARK: What a card holds

    private static let marker = "SECRETMARK"

    func testNothingPrivateIsInACard() throws {
        let m = Self.marker
        var room = SavedRoom(name: "Plain")
        let link = RoomGuestLink(meetingID: 987654321987, passcode: m, joinURL: "https://x.test/\(m)", account: m, name: m)
        room.guestLink = link
        room.personalLink = link
        room.cameraUID = m
        room.micUID = m
        room.layoutID = m
        room.appsToOpen = [m]
        room.sessionIDs = [m]
        room.keptPeople = [KeptPerson(id: UUID(), name: m, kind: .person)]
        room.lastUsed = Date()
        var setup = RoomSetup()
        setup.screens = [ScreenAnswer(identity: ScreenIdentity(uuid: m, name: m), use: .audience)]
        setup.extraMics = [m]
        setup.secondCamera = m
        setup.secondCameraName = m
        setup.laptop = m
        setup.screenPicture = m
        setup.background = RoomBackground(kind: "image", picture: RoomPictureRules.key(m))
        setup.uses = RoomScreenUses(audience: true)
        var part = RoomLayoutPart(role: .picture, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))
        part.picture = RoomPictureRules.key(m)
        setup.ownLayouts = [RoomOwnLayout(name: "Mine", parts: [part])]
        setup.share = RoomKeptShare.switched(nil, on: true)
        room.setup = setup
        let text = String(decoding: try JSONEncoder().encode(RoomWebCard.make(room)), as: UTF8.self)
        XCTAssertFalse(text.contains(m), text)
        XCTAssertFalse(text.contains("987654321987"), text)
        XCTAssertNil(RoomWebCard.make(room).fields["background"])
    }

    func testAPartsPictureStaysOnThisMacAndABuiltInNameTravels() {
        var mine = RoomLayoutPart(role: .picture, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))
        mine.picture = RoomPictureRules.key("abc")
        var builtIn = RoomLayoutPart(role: .screen, rect: UnitRect(x: 0.5, y: 0.5, w: 0.5, h: 0.5))
        builtIn.picture = "ocean"
        var room = SavedRoom(name: "R")
        room.setup = RoomSetup()
        room.setup?.ownLayouts = [RoomOwnLayout(id: "L", name: "Mine", parts: [mine, builtIn])]
        let card = RoomWebCard.make(room)
        var layouts = card.fields["ownLayouts"]!.read([RoomOwnLayout].self)!
        XCTAssertNil(layouts[0].parts[0].picture)
        XCTAssertEqual(layouts[0].parts[1].picture, "ocean")
        XCTAssertTrue(RoomWebCard.changes(name: nil, fields: card.fields, in: room).allSatisfy {
            if case .saveLayout = $0 { return false }; return true
        }, "the same card changes no layout")
        // Moved on the web: the picture here stays, by layout and part.
        layouts[0].parts[0].rect.x = 0.25
        let back = RoomWebCard.changes(name: nil, fields: ["ownLayouts": RoomJSON.of(layouts)!], in: room)
        let after = RoomChangeRules.apply(back, to: room, RoomChangeFacts(), confirmed: true).room
        XCTAssertEqual(after.setup?.ownLayouts[0].parts[0].picture, mine.picture)
        XCTAssertEqual(after.setup?.ownLayouts[0].parts[0].rect.x, 0.25)
    }

    func testAPictureLayoutWithNoPictureShowsSomething() {
        let room = SavedRoom(name: "R")
        func layout(_ word: String, hasPicture: Bool = false) -> RoomAudienceLayout? {
            let changes = RoomWebCard.changes(name: nil, fields: ["audienceLayout": .string(word)], in: room,
                                              hasPicture: hasPicture)
            return RoomChangeRules.apply(changes, to: room, RoomChangeFacts()).room.setup?.audience.layout
        }
        XCTAssertEqual(layout("parts:picture"), .room)
        XCTAssertEqual(layout("parts:chat,picture"), .parts([.chat]))
        XCTAssertEqual(layout("parts:picture", hasPicture: true), .parts([.picture]))
    }

    // MARK: The first sync, and both sides

    func testFirstSyncSendsEveryRoomOnce() async {
        let mac = CardMac()
        mac.visit.library.add(name: "Second")
        await mac.link.run()
        XCTAssertEqual(mac.service.rows["a"]?.count, 2)
        XCTAssertTrue(mac.link.isOnWeb(mac.id))
        XCTAssertFalse(mac.link.isOnWeb(UUID()))
        XCTAssertEqual(mac.posts.count, 2)
        await mac.link.run()
        mac.start()
        await mac.link.run()
        XCTAssertEqual(mac.posts.count, 2, "nothing changed, nothing sent")
    }

    func testTheRoomsAreCopiedOnceBeforeTheFirstSync() async throws {
        let mac = CardMac()
        let folder = mac.visit.library.folder
        let file = folder.appendingPathComponent(RoomLibrary.fileName), copy = folder.appendingPathComponent(RoomCardLink.beforeName)
        let was = try Data(contentsOf: file)
        await mac.link.run()
        XCTAssertEqual(try Data(contentsOf: copy), was)
        mac.visit.library.update(mac.visit.library.rooms[0].id) { $0.name = "Another name" }
        await mac.link.run()
        XCTAssertEqual(try Data(contentsOf: copy), was, "never written over")
    }

    func testEachSidesChangesMeetFieldByField() async {
        let mac = CardMac()
        await mac.link.run()
        mac.edit { $0.questionsOn = true }
        mac.service.web("a", mac.id) { $0.fields["countdown"] = .int(10); $0.name = "From the web" }
        await mac.link.run()
        XCTAssertEqual(mac.room.setup?.countdown, 10)
        XCTAssertEqual(mac.room.name, "From the web")
        XCTAssertTrue(mac.room.questionsOn)
        XCTAssertEqual(mac.there()?.card.fields["questions"], .bool(true))
        XCTAssertEqual(mac.there()?.card.fields["countdown"], .int(10))
        XCTAssertEqual(mac.published, 1)
        XCTAssertFalse(mac.posts.last!.body.contains("countdown"), "only what changed here is sent")
    }

    func testBothChangedTheSameTheLaterStands() async {
        let mac = CardMac()
        await mac.link.run()
        mac.edit { $0.setup?.countdown = 5 }
        mac.time = 2_000
        mac.service.web("a", mac.id, at: 3_000) { $0.fields["countdown"] = .int(10) }
        await mac.link.run()
        XCTAssertEqual(mac.room.setup?.countdown, 10)
        mac.edit { $0.setup?.countdown = 0 }
        mac.time = 9_000
        mac.service.web("a", mac.id, at: 4_000) { $0.fields["countdown"] = .int(3) }
        await mac.link.run()
        XCTAssertEqual(mac.room.setup?.countdown, 0)
        XCTAssertEqual(mac.there()?.card.fields["countdown"], .int(0))
    }

    func testAnOpenRoomIsNotChangedUntilItCloses() async {
        let mac = CardMac()
        await mac.link.run()
        XCTAssertTrue(mac.visit.open(mac.id))
        let before = mac.room
        mac.service.web("a", mac.id) { $0.fields["questions"] = .bool(true); $0.name = "Renamed" }
        await mac.link.run()
        XCTAssertEqual(mac.room.name, before.name)
        XCTAssertFalse(mac.room.questionsOn)
        // A change made in the open room goes, and does not take the web's with it.
        mac.edit { $0.recordOnOpen = true }
        await mac.link.run()
        XCTAssertEqual(mac.there()?.card.fields["questions"], .bool(true))
        XCTAssertEqual(mac.there()?.card.name, "Renamed")
        mac.start()
        await mac.link.run()
        XCTAssertEqual(mac.room.name, "Renamed")
        XCTAssertTrue(mac.room.questionsOn)
        XCTAssertTrue(mac.room.recordOnOpen)
    }

    func testARoomMadeOnTheWebIsAdded() async {
        let mac = CardMac()
        let id = UUID()
        mac.service.web("a", id) { $0.name = "On the go"; $0.fields = ["guests": .bool(true), "newThing": .int(1), "picture": .string("planner")] }
        await mac.link.run()
        XCTAssertEqual(mac.visit.library.room(id)?.name, "On the go")
        XCTAssertEqual(mac.visit.library.room(id)?.remotePeople, .askToComeIn)
        XCTAssertEqual(mac.there(id)?.card.fields["newThing"], .int(1), "a field not known here is kept")
        XCTAssertEqual(mac.posts.count, 1, "only this Mac's own room went up")
    }

    // MARK: Nothing is lost

    func testAnEmptyOrDamagedAnswerChangesNothing() async {
        let mac = CardMac()
        mac.visit.library.add(name: "Second")
        await mac.link.run()
        let before = mac.visit.library.rooms
        for data in ["", "{}", "[]", #"{"cards":[],"gone":[]}"#, #"{"cards":[{"room":"x"}],"gone":["y"]}"#] {
            mac.service.fail = (200, Data(data.utf8))
            await mac.link.run()
            XCTAssertEqual(mac.visit.library.rooms, before, data)
        }
        XCTAssertTrue(mac.visit.library.deleted.isEmpty)
    }

    func testBusyWaitsAndLosesNothing() async {
        let mac = CardMac()
        mac.service.fail = (503, Data(#"{"retryMs":20000}"#.utf8))
        await mac.link.run()
        let calls = mac.service.calls.count
        mac.service.fail = nil
        mac.uptime += 19
        await mac.link.run()
        XCTAssertEqual(mac.service.calls.count, calls, "waits as long as told")
        mac.uptime += 2
        await mac.link.run()
        XCTAssertEqual(mac.there()?.card.name, "First room")
    }

    func testDeletedOnAnotherMacGoesToDeletedOnceAndCanComeBack() async {
        let mac = CardMac()
        let second = mac.visit.library.add(name: "Second").id
        await mac.link.run()
        let id = second
        mac.service.rows["a"]?[id.uuidString]?.deleted = true
        await mac.link.run()
        XCTAssertNil(mac.visit.library.room(id))
        XCTAssertEqual(mac.visit.library.deleted.map(\.room.id), [id])
        mac.visit.library.restore(id)
        await mac.link.run()
        XCTAssertNotNil(mac.visit.library.room(id), "brought back, it stays")
    }

    func testDeletingHereTellsTheWebAndNeverComesBack() async {
        let mac = CardMac()
        let second = mac.visit.library.add(name: "Second").id
        await mac.link.run()
        let id = second
        mac.visit.library.delete(id)
        await mac.link.run()
        XCTAssertEqual(mac.there(id)?.deleted, true)
        XCTAssertNil(mac.visit.library.room(id))
        // A room only missing from the file is not a deleted one.
        let other = mac.id
        try? FileManager.default.removeItem(at: mac.folder.appendingPathComponent(RoomLibrary.fileName))
        try? FileManager.default.removeItem(at: mac.folder.appendingPathComponent(RoomLibrary.backupName))
        mac.start()
        await mac.link.run()
        XCTAssertEqual(mac.there(other)?.deleted, false)
        XCTAssertNotNil(mac.visit.library.room(other), "it comes back from the web")
    }

    func testAnotherAccountsRoomsAreNeverMixed() async {
        let mac = CardMac()
        await mac.link.run()
        let mine = mac.id
        let theirs = UUID()
        mac.service.web("b", theirs) { $0.name = "B's room" }
        mac.who = RoomCardSignIn(account: "b", token: "b")
        await mac.link.run()
        XCTAssertNil(mac.there(mine, token: "b"), "A's room never goes to B")
        XCTAssertNotNil(mac.visit.library.room(theirs))
        // B's web saying something of A's room changes nothing of it.
        mac.service.web("b", mine) { $0.name = "Taken" }
        await mac.link.run()
        XCTAssertEqual(mac.visit.library.room(mine)?.name, "First room")
        mac.who = RoomCardSignIn(account: "a", token: "a")
        await mac.link.run()
        XCTAssertNil(mac.there(theirs), "B's room never goes to A")
    }

    func testSigningOutMidwayAppliesNothing() async {
        let mac = CardMac()
        await mac.link.run()
        mac.service.web("a", mac.id) { $0.name = "Late" }
        mac.service.during = { mac.who = nil }
        await mac.link.run()
        XCTAssertEqual(mac.room.name, "First room")
        let calls = mac.service.calls.count
        await mac.link.run()
        XCTAssertEqual(mac.service.calls.count, calls, "signed out, nothing at all")
    }

    // MARK: Off the web

    func testControlFromTheWebOffTakesItOffAndOnMakesItAgain() async {
        let mac = CardMac()
        await mac.link.run()
        mac.edit { $0.webControl = false }
        await mac.link.run()
        XCTAssertNil(mac.there())
        XCTAssertTrue(mac.service.calls.contains { $0.path.hasSuffix("/delete") && $0.body.contains(#""off":true"#) })
        mac.edit { $0.webControl = nil }
        await mac.link.run()
        XCTAssertEqual(mac.there()?.rev, 1)
    }

    func testTakenOffByAnotherMacIsNotMadeAgainByItself() async {
        let mac = CardMac()
        await mac.link.run()
        mac.service.rows["a"] = [:]
        await mac.link.run()
        XCTAssertNil(mac.there(), "nothing changed here")
        mac.edit { $0.questionsOn = true }
        await mac.link.run()
        XCTAssertNil(mac.there(), "the send that met 404 does not make it")
        await mac.link.run()
        XCTAssertNil(mac.there(), "nor the next sync")
        mac.start()
        await mac.link.run()
        XCTAssertNil(mac.there())
        // Changed here again: it goes.
        mac.edit { $0.recordOnOpen = true }
        await mac.link.run()
        XCTAssertEqual(mac.there()?.card.fields["recordOnOpen"], .bool(true))
    }

    func testTakenOffThenSwitchedOnHereMakesItAgain() async {
        let mac = CardMac()
        await mac.link.run()
        mac.service.rows["a"] = [:]
        mac.edit { $0.questionsOn = true }
        await mac.link.run()
        mac.edit { $0.webControl = false }
        await mac.link.run()
        mac.edit { $0.webControl = nil }
        await mac.link.run()
        XCTAssertNotNil(mac.there())
    }

    func testATooLongCardIsNotAskedForAgain() async {
        let mac = CardMac()
        mac.service.fail = nil
        await mac.link.run()
        mac.edit { $0.questionsOn = true }
        mac.service.during = { [unowned mac] in
            mac.service.fail = mac.service.calls.last?.path == "POST /api/rooms/cards" ? (413, Data()) : nil
        }
        await mac.link.run()
        await mac.link.run()
        XCTAssertEqual(mac.posts.count, 2)
        XCTAssertTrue(mac.room.questionsOn)
    }

    func testWithItsMemoryLostWhatIsHereStays() async {
        let mac = CardMac()
        mac.edit { $0.questionsOn = true }
        await mac.link.run()
        try? FileManager.default.removeItem(at: mac.folder.appendingPathComponent(RoomCardLink.fileName))
        try? FileManager.default.removeItem(at: mac.folder.appendingPathComponent("rooms-web.backup.json"))
        mac.edit { $0.questionsOn = false }
        mac.service.web("a", mac.id) { $0.fields["countdown"] = .int(10) }
        mac.start()
        await mac.link.run()
        XCTAssertFalse(mac.room.questionsOn)
        XCTAssertEqual(mac.there()?.card.fields["questions"], .bool(false))
        XCTAssertEqual(mac.room.setup?.countdown, 10, "what only the web has comes in")
    }

    // MARK: Sharing

    func testSharingAndStopping() async {
        let mac = CardMac()
        guard case .link(let link) = await mac.link.share(mac.id) else { return XCTFail("no link") }
        XCTAssertEqual(mac.link.link(for: mac.id), link)
        let stopped = await mac.link.stopSharing(mac.id)
        XCTAssertTrue(stopped)
        XCTAssertNil(mac.link.link(for: mac.id))
        mac.edit { $0.webControl = false }
        let off = await mac.link.share(mac.id)
        XCTAssertEqual(off, .webOff)
        mac.who = nil
        let out = await mac.link.share(mac.id)
        XCTAssertEqual(out, .signedOut)
    }

    func testTheLinkThatMarksARoom() {
        let id = UUID()
        let url = URL(string: "greenroom-rooms://room?id=\(id.uuidString)")!
        XCTAssertEqual(RoomCardSync.roomID(from: url, scheme: "greenroom-rooms"), id)
        XCTAssertNil(RoomCardSync.roomID(from: URL(string: "greenroom-rooms://session?id=1")!, scheme: "greenroom-rooms"))
    }
}
