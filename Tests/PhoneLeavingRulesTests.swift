import XCTest

/// When a phone that is a camera counts as gone, in Greenroom Rooms (day 27).
final class PhoneLeavingRulesTests: XCTestCase {

    private func book(onlyWhileHere: Bool = true) -> WifiDeviceBook {
        var book = WifiDeviceBook()
        book.onlyWhileHere = onlyWhileHere
        return book
    }

    @discardableResult
    private func join(_ book: inout WifiDeviceBook, _ id: String, conn: Int, code: Bool = true, now: Double = 0) -> WifiDeviceBook.Admission {
        book.hello(conn: conn, id: id, device: "iPhone", kind: .phone, tokenOK: code, now: now, wall: 0)
    }

    private func listed(_ book: WifiDeviceBook) -> [String] { book.listed.map(\.id) }

    func testStoppedLeavesAtOnceAndTheOldIdIsRefused() {
        var b = book()
        join(&b, "a", conn: 1)
        XCTAssertEqual(listed(b), ["a"])
        XCTAssertEqual(b.remove(id: "a").closeConn, 1)
        XCTAssertEqual(listed(b), [])
        XCTAssertEqual(join(&b, "a", conn: 2, code: false), .removed)
        XCTAssertEqual(join(&b, "a", conn: 3), .accepted(fresh: true, replacing: nil), "a new scan lets it back")
    }

    func testATabClosedWithNoGoodbyeIsLetGoAtOnceAndRemovedAfterTenSeconds() {
        var b = book()
        join(&b, "a", conn: 1)
        b.closed(conn: 1, wall: 0, now: 100)
        XCTAssertEqual(listed(b), [], "not listed while it is waited for")
        XCTAssertEqual(b.followLeaving(now: 109), [])
        XCTAssertEqual(b.followLeaving(now: 110), ["a"])
        _ = b.remove(id: "a")
        XCTAssertEqual(b.followLeaving(now: 200), [])
        XCTAssertEqual(join(&b, "a", conn: 2, code: false), .removed)
    }

    func testAThreeSecondDropComesBackByItself() {
        var b = book()
        join(&b, "a", conn: 1)
        b.closed(conn: 1, wall: 0, now: 100)
        XCTAssertEqual(join(&b, "a", conn: 2, code: false, now: 103), .accepted(fresh: true, replacing: nil))
        XCTAssertEqual(listed(b), ["a"])
        XCTAssertEqual(b.followLeaving(now: 500), [])
    }

    func testLockedTwentySecondsCarriesOn() {
        var b = book()
        join(&b, "a", conn: 1)
        b.frame(conn: 1, now: 99.9)
        b.away(conn: 1, true, now: 100)
        XCTAssertEqual(b.followLeaving(now: 101.5), [])
        XCTAssertEqual(listed(b), ["a"], "two seconds of no picture first")
        XCTAssertEqual(b.followLeaving(now: 102), [])
        XCTAssertEqual(listed(b), [])
        XCTAssertEqual(b.followLeaving(now: 120), [])
        b.away(conn: 1, false, now: 120)
        XCTAssertEqual(listed(b), ["a"])
        XCTAssertEqual(b.followLeaving(now: 500), [])
    }

    func testLockedSixtySecondsIsRemovedAtFortyFiveEvenWhenTheLineDropped() {
        var b = book()
        join(&b, "a", conn: 1)
        b.away(conn: 1, true, now: 100)
        b.closed(conn: 1, wall: 0, now: 103)   // the phone let the line go while locked
        XCTAssertEqual(b.followLeaving(now: 130), [], "away waits longer than a lost line")
        XCTAssertEqual(b.followLeaving(now: 145), ["a"])
    }

    func testAnAwayPhoneWhoseLineDroppedComesBackInTime() {
        var b = book()
        join(&b, "a", conn: 1)
        b.away(conn: 1, true, now: 100)
        b.closed(conn: 1, wall: 0, now: 101)
        join(&b, "a", conn: 2, code: false, now: 120)
        XCTAssertEqual(listed(b), ["a"])
        XCTAssertEqual(b.followLeaving(now: 500), [])
    }

    func testTwoPhones() {
        var b = book()
        join(&b, "a", conn: 1)
        b.frame(conn: 1, now: 10)
        XCTAssertEqual(join(&b, "b", conn: 2, now: 10.5), .busy(otherName: "iPhone"))
        XCTAssertEqual(listed(b), ["a"], "the one that waits is not listed")
        XCTAssertEqual(b.devices.map(\.id), ["a", "b"], "and two of one name stay two")
        _ = b.remove(id: "a")
        XCTAssertEqual(join(&b, "b", conn: 3, code: false, now: 12), .accepted(fresh: true, replacing: nil))
        XCTAssertEqual(listed(b), ["b"])
    }

    func testAPhoneWhosePlaceIsTakenHasToComeBackOrGo() {
        var b = book()
        join(&b, "a", conn: 1)
        join(&b, "b", conn: 2, now: 50)   // a sent nothing, so b takes over
        XCTAssertEqual(listed(b), ["b"])
        XCTAssertEqual(b.followLeaving(now: 60), ["a"])
    }

    // MARK: Remembered (day 31): leaving the picture is not being forgotten

    func testTheRoomClosingKeepsEveryPhoneAndOneComesBackWithNoCode() {
        var b = book()
        join(&b, "a", conn: 1)
        b.leaveAll()
        XCTAssertEqual(listed(b), [])
        XCTAssertEqual(b.devices.map(\.id), ["a"])
        XCTAssertTrue(b.holds(id: "a"), "a room that names it keeps it")
        XCTAssertEqual(join(&b, "a", conn: 2, code: false), .accepted(fresh: true, replacing: nil))
        XCTAssertEqual(listed(b), ["a"])
    }

    func testAPhoneRememberedFromAnEarlierRunIsHeldButNotListedUntilItConnects() {
        var b = WifiDeviceBook(devices: [WifiPairedDevice(id: "a", device: "iPhone", kind: .phone)])
        b.onlyWhileHere = true
        XCTAssertTrue(b.holds(id: "a"))
        XCTAssertEqual(listed(b), [])
        XCTAssertEqual(join(&b, "a", conn: 1, code: false), .accepted(fresh: true, replacing: nil))
        XCTAssertEqual(listed(b), ["a"])
    }

    func testAStoppedPhoneLeavesThePictureStaysRememberedAndCanComeBack() {
        var b = book()
        join(&b, "a", conn: 1)
        b.leave(id: "a")
        XCTAssertEqual(listed(b), [])
        XCTAssertFalse(b.holds(id: "a"))
        XCTAssertEqual(b.closed(conn: 1, wall: 0, now: 100), "a")
        XCTAssertEqual(b.followLeaving(now: 500), [], "nothing is waited for")
        XCTAssertEqual(b.devices.map(\.id), ["a"])
        XCTAssertEqual(join(&b, "a", conn: 2, code: false, now: 600), .accepted(fresh: true, replacing: nil))
        XCTAssertTrue(b.holds(id: "a"))
    }

    func testAPhoneNotBackInTimeLeavesAndIsBackByItselfLater() {
        var b = book()
        join(&b, "a", conn: 1)
        b.away(conn: 1, true, now: 100)
        XCTAssertEqual(b.followLeaving(now: 145), ["a"])
        b.leave(id: "a")
        XCTAssertFalse(b.holds(id: "a"))
        XCTAssertEqual(b.followLeaving(now: 146), [], "said once")
        b.away(conn: 1, false, now: 200)   // it woke on the same line
        XCTAssertEqual(listed(b), ["a"])
        XCTAssertTrue(b.holds(id: "a"))
    }

    func testRemovedFromTheRoomNeedsANewScanAndIsStillRemembered() {
        var b = book()
        join(&b, "a", conn: 1)
        XCTAssertEqual(b.sendAway(id: "a"), 1)
        XCTAssertEqual(b.devices.map(\.id), ["a"])
        XCTAssertEqual(join(&b, "a", conn: 2, code: false), .removed)
        b.leaveAll()
        XCTAssertEqual(join(&b, "a", conn: 3, code: false), .removed, "nor at the next room")
        XCTAssertEqual(join(&b, "a", conn: 4), .accepted(fresh: true, replacing: nil))
        b.leaveAll()
        XCTAssertEqual(join(&b, "a", conn: 5, code: false), .accepted(fresh: true, replacing: nil))
    }

    func testForgottenIsGoneAndRefused() {
        var b = book()
        join(&b, "a", conn: 1)
        _ = b.remove(id: "a")
        XCTAssertEqual(b.devices, [])
        XCTAssertFalse(b.holds(id: "a"))
        XCTAssertEqual(join(&b, "a", conn: 2, code: false), .removed)
    }

    func testTheSamePhoneWithANewPageTakesTheOldEntrysPlace() {
        var b = book()
        join(&b, "a", conn: 1)
        b.leaveAll()
        join(&b, "new", conn: 2)
        XCTAssertEqual(b.devices.map(\.id), ["new"])
        XCTAssertEqual(b.lastMerge?.oldID, "a")
    }

    /// What 1.19.1 saved is read as it is, and listed for Settings.
    func testTheSavedListOfTheOlderAppIsReadAsItIs() {
        let saved = Data(#"[{"id":"a","device":"iPhone","kind":"phone","lastSeen":1},{"id":"b","device":"iPhone","kind":"phone","lastSeen":2}]"#.utf8)
        let devices = WifiDeviceRules.decode(saved)
        XCTAssertEqual(devices.map(\.id), ["a", "b"])
        let rows = RoomRememberedPhone.list(devices)
        XCTAssertEqual(rows.map(\.id), devices.map { Camera2Rules.wifiDeviceUID($0.id) })
        XCTAssertNotEqual(rows[0].name, rows[1].name)
        let ask = rows[0].forgetPrompt
        XCTAssertEqual(ask.presses.map(\.kind), [.destructive, .wayOut])
    }

    func testAPageNeverSeenBeforeIsAskedToScan() {
        var b = book()
        XCTAssertEqual(join(&b, "old", conn: 1, code: false), .removed)
    }

    func testTheEverydayAppRemembersAsBefore() {
        var b = book(onlyWhileHere: false)
        XCTAssertEqual(join(&b, "x", conn: 9, code: false), .notPaired)
        join(&b, "a", conn: 1)
        b.away(conn: 1, true, now: 100)
        b.closed(conn: 1, wall: 0, now: 101)
        XCTAssertEqual(listed(b), ["a"])
        XCTAssertEqual(b.followLeaving(now: 1000), [])
        XCTAssertEqual(WifiDeviceRules.rows(book: b, now: 1000, sending: false).map(\.link), [.notConnected])
    }

    func testAGoodbyeThatLeavesIsReadApartFromOneThatDoesNot() {
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"bye","reason":"stop","leave":true}"#), .leave("stop"))
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"bye","reason":"reconnecting"}"#), .bye("reconnecting"))
    }

    func testTheRoomsPages() {
        func name(_ path: String, _ secure: Bool, _ rooms: Bool) -> String? {
            PhonePageRules.file(for: path, secure: secure, rooms: rooms)?.name
        }
        XCTAssertEqual(name("/", false, true), "room-intro.html")
        XCTAssertEqual(PhonePageRules.file(for: "/cam", secure: true, rooms: true),
                       .init(name: "room-cam.html", everyday: "cam.html"))
        XCTAssertEqual(name("/room-cam.js", true, true), "room-cam.js")
        XCTAssertEqual(name("/mona-sans.woff2", true, true), "mona-sans.woff2")
        XCTAssertEqual(name("/room-welcome.jpg", false, true), "room-welcome.jpg")
        XCTAssertEqual(name("/room-stopped.jpg", true, true), "room-stopped.jpg")
        XCTAssertNil(name("/room-welcome.jpg", false, false))
        XCTAssertNil(name("/room-stopped.jpg", true, false))
        XCTAssertEqual(WifiHTTPResponse.contentType(forFile: "room-welcome.jpg"), "image/jpeg")
        XCTAssertEqual(name("/", false, false), "intro.html")
        XCTAssertEqual(name("/cam", true, false), "cam.html")
        for path in ["/room-cam.js", "/room-cam.css", "/mona-sans.woff2"] { XCTAssertNil(name(path, true, false)) }
        let html = #"<script src="/rules.js"></script><script src="/cam.js"></script><script src="/room-cam.js"></script>"#
        XCTAssertEqual(PhonePageRules.versionedHTML(html, version: "7", rooms: true),
                       #"<script src="/rules.js?v=7"></script><script src="/cam.js?v=7"></script><script src="/room-cam.js?v=7"></script>"#)
    }
}
