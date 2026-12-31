//
//  RoomTwiceTests.swift
//  GreenroomTests
//
//  Nothing told twice, and everything that opens closes.
//

import XCTest

final class RoomTwiceTests: XCTestCase {
    private func model() -> RoomModel {
        var m = RoomModel(room: SavedRoom(name: "Office"))
        m.people = [RoomPerson(id: "you", name: "You", tint: .wheat, place: "This Mac", isYou: true),
                    RoomPerson(id: "maya", name: "Maya", tint: .wheat, place: "Participant", isRemote: true)]
        return m
    }

    private func recording(_ did: @escaping (String) -> Void) -> RoomActions {
        var a = RoomActions()
        a.chooseTab = { did("open \($0.panel.rawValue)") }
        a.closeCard = { did("close") }
        a.toggleAudienceScreen = { did("open audience") }
        a.audience.closeCard = { did("close audience") }
        a.peoplePopOut = { did("window people") }
        a.peopleBringBack = { did("window gone") }
        a.panelBringBack = { _ in did("window gone") }
        return a
    }

    func testTheRoomOnScreenIsOneAnswer() {
        XCTAssertFalse(RoomQuiet.seen(open: false, barCards: true, windowLooked: true))
        XCTAssertTrue(RoomQuiet.seen(open: true, barCards: true, windowLooked: false), "the bar is seen over Keynote")
        XCTAssertFalse(RoomQuiet.seen(open: true, barCards: false, windowLooked: true), "the small G says nothing")
        XCTAssertTrue(RoomQuiet.seen(open: true, barCards: nil, windowLooked: true))
        XCTAssertFalse(RoomQuiet.seen(open: true, barCards: nil, windowLooked: false))
    }

    func testAPanelPressedAgainCloses() {
        var did: [String] = []
        let a = recording { did.append($0) }
        var m = model()
        a.togglePanel(.people, in: m)
        XCTAssertEqual(did, ["open people"])
        (did, m.cardOpen, m.tab) = ([], true, .people)
        a.togglePanel(.people, in: m)
        XCTAssertEqual(did, ["close"])
        (did, m.peopleIsOut) = ([], true)
        a.togglePanel(.people, in: m)
        XCTAssertEqual(did.first, "window gone")
        XCTAssertFalse(did.contains("open people"))
    }

    /// Folded into the bar, a card left over beside the unseen picture is not something a press can close.
    func testTheBarOpensTheWindowWhateverWasBesideThePicture() {
        var did: [String] = []
        var m = model()
        (m.cardOpen, m.tab) = (true, .people)
        recording { did.append($0) }.openingTheRoom(for: m).togglePanel(.people, in: m)
        XCTAssertEqual(did, ["window people"])
    }

    func testDisplaysPressedAgainCloses() {
        var did: [String] = []
        let a = recording { did.append($0) }
        var m = model()
        a.toggleDisplays(in: m)
        XCTAssertEqual(did, ["open audience"])
        var audience = RoomAudience()
        (audience.isCardOpen, audience.asked) = (true, true)
        (did, m.audience) = ([], audience)
        a.toggleDisplays(in: m)
        XCTAssertEqual(did, ["close audience"])
        (did, m.windowsOut) = ([], [.audience])
        a.toggleDisplays(in: m)
        XCTAssertEqual(did.first, "window gone")
        XCTAssertFalse(did.contains("open audience"))
    }

    /// AppKit greys Close out for a window with no close button of its own, so \u{2318}W did nothing.
    func testAPoppedOutWindowKeepsItsCloseKey() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/RoomChatWindow.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("item.action == #selector(NSWindow.performClose(_:)) || super.validateMenuItem(item)"))
    }
}
