import XCTest

/// R47: remembered phone and browser cameras: the pairing and connection state machine and the rows the lists show.
final class WifiDeviceRulesTests: XCTestCase {

    private func book(_ ids: String...) -> WifiDeviceBook {
        WifiDeviceBook(devices: ids.map { WifiPairedDevice(id: $0, device: "iPhone", kind: .phone) })
    }

    // MARK: Pairing (R47.1, R47.4)

    // Spec: studio-recording R47.1
    func testFirstHelloWithTheCodePairsAndGoesLive() {
        var b = WifiDeviceBook()
        let a = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: true, now: 0)
        XCTAssertEqual(a, .accepted(fresh: true, replacing: nil))
        XCTAssertEqual(b.devices.map(\.id), ["A"])
        XCTAssertEqual(b.live?.deviceID, "A")
        XCTAssertEqual(b.link(of: "A", now: 0), .ready, "connected socket, no picture yet: Ready")
    }

    // Spec: studio-recording R47.4
    func testUnknownDeviceWithoutTheCodeIsRefused() {
        var b = WifiDeviceBook()
        XCTAssertEqual(b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0), .notPaired)
        XCTAssertTrue(b.devices.isEmpty)
        XCTAssertNil(b.live)
    }

    // Spec: studio-recording R47.4
    func testKnownDeviceNeedsNoCode() {
        var b = book("A")
        XCTAssertEqual(b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0), .accepted(fresh: true, replacing: nil))
    }

    // Spec: studio-recording R47.4
    func testRemovedDeviceIsRefusedUntilItScansAgain() {
        var b = book("A")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        let r = b.remove(id: "A")
        XCTAssertEqual(r, .init(existed: true, closeConn: 1), "the live socket is told and closed")
        XCTAssertNil(b.live)
        XCTAssertTrue(b.devices.isEmpty)
        XCTAssertEqual(b.hello(conn: 2, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 1), .removed)
        XCTAssertTrue(b.devices.isEmpty, "a refused device is not remembered again")
        XCTAssertEqual(b.hello(conn: 3, id: "A", device: "iPhone", kind: .phone, tokenOK: true, now: 2), .accepted(fresh: true, replacing: nil),
                       "scanning the new code pairs it again")
        XCTAssertEqual(b.devices.map(\.id), ["A"])
        XCTAssertEqual(b.hello(conn: 4, id: "Z", device: "iPhone", kind: .phone, tokenOK: false, now: 3), .notPaired, "never paired is not 'removed'")
    }

    // Spec: studio-recording R47.4
    func testRemovingADeviceThatIsNotLiveClosesNothing() {
        var b = book("A", "B")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        XCTAssertEqual(b.remove(id: "B"), .init(existed: true, closeConn: nil))
        XCTAssertEqual(b.live?.deviceID, "A")
        XCTAssertEqual(b.remove(id: "nope"), .init(existed: false, closeConn: nil))
    }

    // Spec: studio-recording R47.1
    func testAPageWithoutAnIdIsRememberedByItsLabel() {
        var b = WifiDeviceBook()
        _ = b.hello(conn: 1, id: nil, device: "iPhone", kind: .phone, tokenOK: true, now: 0)
        XCTAssertEqual(b.devices.first?.id, "legacy-iphone")
        _ = b.hello(conn: 2, id: "", device: "iPhone", kind: .phone, tokenOK: false, now: 1)
        XCTAssertEqual(b.devices.count, 1, "same label, same device")
    }

    // MARK: One live sender (R47.5)

    // Spec: studio-recording R47.5
    func testASecondDeviceWaitsWhileTheFirstIsSending() {
        var b = book("A")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        b.frame(conn: 1, now: 10)
        let r = b.hello(conn: 2, id: "B", device: "Android", kind: .phone, tokenOK: true, now: 10.5)
        XCTAssertEqual(r, .busy(otherName: "iPhone"))
        XCTAssertEqual(b.live?.deviceID, "A", "the sender is never taken over")
        XCTAssertEqual(b.devices.map(\.id), ["A", "B"], "but the newcomer stays paired")
    }

    // Spec: studio-recording R47.5
    func testASecondDeviceTakesOverAnIdleOne() {
        var b = book("A")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        b.frame(conn: 1, now: 1)
        let r = b.hello(conn: 2, id: "B", device: "Android", kind: .phone, tokenOK: true, now: 20)   // A stopped sending long ago
        XCTAssertEqual(r, .accepted(fresh: true, replacing: 1))
        XCTAssertEqual(b.live?.deviceID, "B")
        XCTAssertEqual(b.closed(conn: 1), nil, "the replaced socket closing changes nothing")
        XCTAssertEqual(b.live?.deviceID, "B")
    }

    // Spec: studio-recording R47.5
    func testAnAwayDeviceIsNotSending() {
        var b = book("A")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        b.frame(conn: 1, now: 5)
        b.away(conn: 1, true)
        XCTAssertEqual(b.link(of: "A", now: 5.1), .ready)
        XCTAssertEqual(b.hello(conn: 2, id: "B", device: "x", kind: .browser, tokenOK: true, now: 5.2), .accepted(fresh: true, replacing: 1))
    }

    // Spec: studio-recording R47.5
    func testTheSameDeviceOnANewSocketReplacesItsOldOneEvenWhileSending() {
        var b = book("A")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        b.frame(conn: 1, now: 3)
        XCTAssertEqual(b.hello(conn: 2, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 3.1), .accepted(fresh: true, replacing: 1),
                       "a phone that switched wifi comes back on a new socket")
        XCTAssertEqual(b.live?.conn, 2)
    }

    // Spec: studio-recording R47.5
    func testARepeatedHelloOnTheSameSocketIsNotANewSession() {
        var b = book("A")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        b.frame(conn: 1, now: 1)
        XCTAssertEqual(b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 1.5), .accepted(fresh: false, replacing: nil))
        XCTAssertEqual(b.link(of: "A", now: 1.5), .connected, "the picture is not forgotten")
    }

    // MARK: States (R47.1, R47.7)

    // Spec: studio-recording R47.1
    func testLinkFollowsThePicturesAndTheSocket() {
        var b = book("A", "B")
        XCTAssertEqual(b.link(of: "A", now: 0), .notConnected)
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        XCTAssertEqual(b.link(of: "A", now: 0), .ready)
        XCTAssertTrue(b.frame(conn: 1, now: 1), "the first picture")
        XCTAssertFalse(b.frame(conn: 1, now: 1.1), "not again")
        XCTAssertEqual(b.link(of: "A", now: 1.5), .connected)
        XCTAssertEqual(b.link(of: "A", now: 3.5), .ready, "no picture for two seconds")
        XCTAssertEqual(b.link(of: "B", now: 1.5), .notConnected)
        XCTAssertEqual(b.closed(conn: 1), "A")
        XCTAssertEqual(b.link(of: "A", now: 1.5), .notConnected)
        XCTAssertEqual(b.devices.map(\.id), ["A", "B"], "closing never forgets a device")
    }

    // Spec: studio-recording R47.7
    func testFramesFromANonLiveSocketAreIgnored() {
        var b = book("A")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        XCTAssertFalse(b.frame(conn: 9, now: 1))
        b.away(conn: 9, true)
        XCTAssertEqual(b.live?.away, false)
        XCTAssertNil(b.closed(conn: 9))
    }

    // Spec: studio-recording R47.7
    func testSilenceLimitIsLongerWhileThePageIsAway() {
        XCTAssertEqual(WifiDeviceRules.silenceLimit(away: false), 10)
        XCTAssertGreaterThan(WifiDeviceRules.silenceLimit(away: true), 10)
    }

    // Spec: studio-recording R47.6
    func testDisconnectKeepsThePairingAndRemoveForgetsIt() {
        var b = book("A")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        XCTAssertEqual(b.pause(id: "A"), 1)
        XCTAssertNil(b.live)
        XCTAssertEqual(b.devices.map(\.id), ["A"], "paired still")
        XCTAssertNil(b.pause(id: "A"), "nothing live to disconnect")
        XCTAssertEqual(b.hello(conn: 2, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 5), .accepted(fresh: true, replacing: nil),
                       "it can connect again with no code")
    }

    // Spec: studio-recording R47.8
    func testStoppingTheServerLetsGoOfTheSocketOnly() {
        var b = book("A")
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        b.dropLive()
        XCTAssertNil(b.live)
        XCTAssertEqual(b.devices.count, 1)
    }

    // MARK: Rows (R47.1, R47.2)

    // Spec: studio-recording R47.1
    func testRowsNameAndUIDAndState() {
        var b = WifiDeviceBook(devices: [WifiPairedDevice(id: "A", device: "iPhone", kind: .phone),
                                         WifiPairedDevice(id: "B", device: "Chrome", kind: .browser)])
        _ = b.hello(conn: 1, id: "B", device: "Chrome", kind: .browser, tokenOK: false, now: 0)
        let rows = WifiDeviceRules.rows(book: b, now: 0, sending: true)
        XCTAssertEqual(rows.map(\.name), ["iPhone (Wi-Fi)", "Chrome browser camera"])
        XCTAssertEqual(rows.map(\.link), [.notConnected, .connected])
        XCTAssertEqual(rows.map(\.uid), ["greenroom.wifi-phone.A", "greenroom.wifi-phone.B"])
        XCTAssertEqual(WifiDeviceRules.liveUID(rows), "greenroom.wifi-phone.B")
        XCTAssertEqual(WifiDeviceRules.rows(book: b, now: 0, sending: false).map(\.link), [.notConnected, .ready])
    }

    // Spec: studio-recording R47.8
    func testTwoBrowsersWithOneNameAreToldApart() {
        let b = WifiDeviceBook(devices: [WifiPairedDevice(id: "A", device: "Safari", kind: .browser),
                                         WifiPairedDevice(id: "B", device: "Safari", kind: .browser),
                                         WifiPairedDevice(id: "C", device: "Browser", kind: .browser)])
        XCTAssertEqual(WifiDeviceRules.rows(book: b, now: 0, sending: false).map(\.name),
                       ["Safari browser camera", "Safari browser camera (2)", "Browser camera"])
    }

    func testTwoPhonesOfOneModelAreToldApartAndNeverNamedAfterTheMacUser() {
        let b = WifiDeviceBook(devices: [WifiPairedDevice(id: "A", device: "iPhone", kind: .phone),
                                         WifiPairedDevice(id: "B", device: "iPhone", kind: .phone),
                                         WifiPairedDevice(id: "C", device: "Pixel 8", kind: .phone)])
        XCTAssertEqual(WifiDeviceRules.rows(book: b, now: 0, sending: false).map(\.name),
                       ["iPhone (Wi-Fi)", "iPhone (Wi-Fi) (2)", "Pixel 8 (Wi-Fi)"])
    }

    // Spec: studio-recording R47.1
    func testCardNames() {
        XCTAssertEqual(WifiDeviceRules.cardName(device: "iPhone", kind: .phone), "iPhone (Wi-Fi)")
        XCTAssertEqual(WifiDeviceRules.cardName(device: "", kind: .browser), "Browser camera")
    }

    // MARK: The log (R47.2)

    private func row(_ id: String, _ link: WifiLink, name: String = "iPhone") -> WifiDeviceRow {
        WifiDeviceRow(id: id, uid: Camera2Rules.wifiDeviceUID(id), name: name, kind: .phone, link: link)
    }

    // Spec: studio-recording R47.2
    func testEveryChangeIsOneLogLine() {
        let t = WifiDeviceRules.transitions
        XCTAssertEqual(t([], [row("A", .ready)]), ["iPhone paired", "iPhone connected"])
        XCTAssertEqual(t([], [row("A", .notConnected)]), ["iPhone paired"], "loaded from the saved list at launch is also 'paired'")
        XCTAssertEqual(t([row("A", .notConnected)], [row("A", .ready)]), ["iPhone connected"])
        XCTAssertEqual(t([row("A", .ready)], [row("A", .connected)]), ["iPhone sending"])
        XCTAssertEqual(t([row("A", .connected)], [row("A", .ready)]), ["iPhone stopped"])
        XCTAssertEqual(t([row("A", .connected)], [row("A", .notConnected)]), ["iPhone gone"])
        XCTAssertEqual(t([row("A", .ready)], [row("A", .notConnected)]), ["iPhone gone"])
        XCTAssertEqual(t([row("A", .notConnected)], [row("A", .connected)]), ["iPhone connected", "iPhone sending"])
        XCTAssertEqual(t([row("A", .connected)], []), ["iPhone removed"])
        XCTAssertEqual(t([row("A", .ready)], [row("A", .ready)]), [])
    }

    // MARK: Saved choices, saving, listening

    // Spec: studio-recording R47.1
    func testCameraIDsRoundTrip() {
        let uid = Camera2Rules.wifiDeviceUID("abc-123")
        XCTAssertTrue(Camera2Rules.isWifiPhone(uid))
        XCTAssertTrue(Camera2Rules.isWifiPhone(Camera2Rules.wifiPhoneUID), "the id an older build saved")
        XCTAssertFalse(Camera2Rules.isWifiPhone("greenroom.wifi-phonex"))
        XCTAssertEqual(Camera2Rules.wifiDeviceID(fromUID: uid), "abc-123")
        XCTAssertNil(Camera2Rules.wifiDeviceID(fromUID: "usb"))
        XCTAssertNil(Camera2Rules.wifiDeviceID(fromUID: Camera2Rules.wifiPhoneUID))
    }

    // Spec: studio-recording R47.8
    func testAnOlderChoiceMovesToTheDeviceThatIsThere() {
        let devices = [WifiPairedDevice(id: "A", device: "iPhone", kind: .phone, lastSeen: 5),
                       WifiPairedDevice(id: "B", device: "iPad", kind: .phone, lastSeen: 9)]
        let notLive = [row("A", .notConnected), row("B", .notConnected)]
        XCTAssertEqual(WifiDeviceRules.migratedUID(Camera2Rules.wifiPhoneUID, rows: notLive, devices: devices), Camera2Rules.wifiDeviceUID("B"), "most recent")
        let live = [row("A", .ready), row("B", .notConnected)]
        XCTAssertEqual(WifiDeviceRules.migratedUID(Camera2Rules.wifiPhoneUID, rows: live, devices: devices), Camera2Rules.wifiDeviceUID("A"), "the live one")
        XCTAssertEqual(WifiDeviceRules.migratedUID("usb", rows: live, devices: devices), "usb")
        XCTAssertEqual(WifiDeviceRules.migratedUID(Camera2Rules.wifiPhoneUID, rows: [], devices: []), Camera2Rules.wifiPhoneUID)
    }

    // Spec: studio-recording R47.1
    func testSavedListRoundTripsAndToleratesJunk() {
        let list = [WifiPairedDevice(id: "A", device: "iPhone", kind: .phone, lastSeen: 3),
                    WifiPairedDevice(id: "B", device: "Chrome", kind: .browser, lastSeen: 4)]
        XCTAssertEqual(WifiDeviceRules.decode(WifiDeviceRules.encode(list)), list)
        XCTAssertEqual(WifiDeviceRules.decode(nil), [])
        XCTAssertEqual(WifiDeviceRules.decode(Data("not json".utf8)), [])
        XCTAssertEqual(WifiDeviceRules.decode(WifiDeviceRules.encode(list + [list[0]])).count, 2, "no duplicate ids")
    }

    // Spec: studio-recording R47.3
    func testTheServerListensWhileAnyDeviceIsPaired() {
        XCTAssertTrue(WifiDeviceRules.shouldListen(paired: 1, pairing: false, savedPhoneChoice: false))
        XCTAssertTrue(WifiDeviceRules.shouldListen(paired: 0, pairing: true, savedPhoneChoice: false))
        XCTAssertFalse(WifiDeviceRules.shouldListen(paired: 0, pairing: false, savedPhoneChoice: false))
        XCTAssertTrue(WifiCamRules.shouldListen(saved: "", pairing: false, phoneConnected: false, paired: 2))
        XCTAssertFalse(WifiCamRules.shouldListen(saved: "", pairing: false, phoneConnected: false, paired: 0))
        XCTAssertTrue(WifiCamRules.shouldListen(saved: "", mainChoices: [Camera2Rules.wifiDeviceUID("A")], pairing: false, phoneConnected: false))
        XCTAssertGreaterThan(WifiDeviceRules.stopGrace, 0)
    }

    // Spec: studio-recording R47.8
    func testThePairingSheetClosesWhenADeviceIsAdded() {
        XCTAssertTrue(WifiDeviceRules.addedWhileOpen(idsAtOpen: ["A"], idsNow: ["A", "B"]))
        XCTAssertFalse(WifiDeviceRules.addedWhileOpen(idsAtOpen: ["A"], idsNow: ["A"]), "a device that is only reconnecting does not close it")
        XCTAssertFalse(WifiDeviceRules.addedWhileOpen(idsAtOpen: ["A"], idsNow: []))
    }

    // MARK: The wire (R47.1, R47.4, R47.6, R47.7)

    // Spec: studio-recording R47.1
    func testHelloCarriesIdCodeAndKind() {
        let m = WifiCamWire.parsePhoneMessage(#"{"type":"hello","device":"Chrome","kind":"browser","id":"abc","token":"t","codec":"h264","width":1280,"height":720,"fps":30}"#)
        guard case .hello(let h) = m else { return XCTFail() }
        XCTAssertEqual(h.id, "abc"); XCTAssertEqual(h.token, "t"); XCTAssertEqual(h.kind, .browser)
        guard case .hello(let old) = WifiCamWire.parsePhoneMessage(#"{"type":"hello","device":"iPhone","codec":"h264","width":1,"height":2,"fps":3}"#) else { return XCTFail() }
        XCTAssertNil(old.id); XCTAssertNil(old.token); XCTAssertEqual(old.kind, .phone, "an older page: a phone, no id")
    }

    // Spec: studio-recording R47.7
    func testAwayMessage() {
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"away","on":true}"#), .away(true))
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"away","on":false}"#), .away(false))
    }

    // Spec: studio-recording R47.4
    func testMessagesToThePage() {
        XCTAssertEqual(WifiCamWire.removedMessage(macName: "Mac"), #"{"mac":"Mac","type":"removed"}"#)
        XCTAssertEqual(WifiCamWire.closedMessage(macName: "Mac"), #"{"mac":"Mac","type":"closed"}"#)
        XCTAssertTrue(WifiCamWire.pausedMessage(macName: "Mac").contains(#""type":"paused""#))
        XCTAssertTrue(WifiCamWire.notPairedMessage(macName: "Mac").contains(#""type":"refused""#))
        XCTAssertTrue(WifiCamWire.busyMessage(macName: "Mac", other: "iPhone").contains(#""other":"iPhone""#))
    }

    // Spec: studio-recording R47.4
    func testRemoveWords() {
        XCTAssertEqual(WifiDeviceRules.removeMenuTitle(kind: .phone), "Remove this phone\u{2026}")
        XCTAssertEqual(WifiDeviceRules.removeMenuTitle(kind: .browser), "Remove this browser\u{2026}")
        XCTAssertTrue(WifiDeviceRules.removeConfirmTitle(name: "iPhone").contains("iPhone"))
    }

    // MARK: One phone, paired twice (R57.1)

    private func dev(_ id: String, seen: Double = 0, label: String = "iPhone", kind: WifiDeviceKind = .phone) -> WifiPairedDevice {
        WifiPairedDevice(id: id, device: label, kind: kind, lastSeen: seen)
    }

    // Spec: studio-recording R57.1
    func testNewPairingFromTheSameLabelReplacesAnEntryThatIsNotConnected() {
        var b = WifiDeviceBook(devices: [dev("OLD", seen: 5)])
        let a = b.hello(conn: 1, id: "NEW", device: "iPhone", kind: .phone, tokenOK: true, now: 0, wall: 9)
        XCTAssertEqual(a, .accepted(fresh: true, replacing: nil))
        XCTAssertEqual(b.devices.map(\.id), ["NEW"], "one phone, one entry")
        XCTAssertEqual(b.lastMerge, .init(oldID: "OLD", newID: "NEW", device: "iPhone"))
        let rows = WifiDeviceRules.rows(book: b, now: 0, sending: false)
        XCTAssertFalse(rows[0].name.contains("(2)"))
    }

    // Spec: studio-recording R57.1
    func testTwoPhonesThatAreBothConnectedStayDistinct() {
        var b = WifiDeviceBook(devices: [dev("A")])
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)   // A is live
        _ = b.hello(conn: 2, id: "B", device: "iPhone", kind: .phone, tokenOK: true, now: 1)
        XCTAssertEqual(Set(b.devices.map(\.id)), ["A", "B"])
        XCTAssertNil(b.lastMerge)
    }

    // Spec: studio-recording R57.1
    func testADifferentLabelOrKindIsNeverMerged() {
        var b = WifiDeviceBook(devices: [dev("A", label: "Android"), dev("C", label: "Chrome", kind: .browser)])
        _ = b.hello(conn: 1, id: "B", device: "iPhone", kind: .phone, tokenOK: true, now: 0)
        XCTAssertEqual(b.devices.count, 3)
        XCTAssertNil(b.lastMerge)
    }

    // Spec: studio-recording R57.1
    func testKnownIdAndRefusedPairingsNeverMerge() {
        var b = WifiDeviceBook(devices: [dev("A"), dev("B")])
        _ = b.hello(conn: 1, id: "A", device: "iPhone", kind: .phone, tokenOK: false, now: 0)
        XCTAssertNil(b.lastMerge, "a known id is just a hello")
        XCTAssertEqual(b.hello(conn: 2, id: "Z", device: "iPhone", kind: .phone, tokenOK: false, now: 1), .notPaired)
        XCTAssertEqual(b.devices.count, 2, "no code, no merge")
    }

    // Spec: studio-recording R57.1
    func testCleanupKeepsTheEntryASlotUsesAndDropsTheOlderOne() {
        // The owner's list: two "iPhone" entries, the newer one in the First slot.
        let list = [dev("e8ef", seen: 1797160839), dev("d3be", seen: 1797166026)]
        let r = WifiDeviceRules.mergeDuplicates(list, slotIDs: ["d3be"])
        XCTAssertEqual(r.devices.map(\.id), ["d3be"])
        XCTAssertEqual(r.merged.map(\.old), ["e8ef"])
        XCTAssertEqual(r.merged.map(\.keeper), ["d3be"])
    }

    // Spec: studio-recording R57.1
    func testCleanupWithNoSlotKeepsTheMostRecentAndNeverTouchesTwoSlottedPhones() {
        XCTAssertEqual(WifiDeviceRules.mergeDuplicates([dev("a", seen: 1), dev("b", seen: 2)], slotIDs: []).devices.map(\.id), ["b"])
        let two = WifiDeviceRules.mergeDuplicates([dev("a", seen: 1), dev("b", seen: 2)], slotIDs: ["a", "b"])
        XCTAssertEqual(two.devices.map(\.id), ["a", "b"], "two phones, one in each slot, stay two")
        XCTAssertTrue(two.merged.isEmpty)
        let older = WifiDeviceRules.mergeDuplicates([dev("a", seen: 1), dev("b", seen: 2)], slotIDs: ["a"])
        XCTAssertEqual(older.devices.map(\.id), ["a", "b"], "a newer unslotted entry is not dropped over an older slotted one")
    }

    // Spec: studio-recording R57.1
    func testCleanupLeavesDifferentLabelsAndSingletonsAlone() {
        let list = [dev("a", seen: 1), dev("b", seen: 2, label: "Android"), dev("c", seen: 3, label: "Chrome", kind: .browser)]
        XCTAssertEqual(WifiDeviceRules.mergeDuplicates(list, slotIDs: []).devices, list)
    }
}
