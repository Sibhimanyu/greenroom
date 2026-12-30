import XCTest

/// The Keyboard shortcuts card's rows: the Room menu's parts and order, in names that do not change with the room.
final class RoomShortcutPageTests: XCTestCase {
    private let usual = Dictionary(uniqueKeysWithValues: RoomKey.allCases.map { ($0, RoomShortcutRules.usual($0)) })

    func testRowsAreTheMenusOrderAndParts() {
        let page = RoomsShortcutPage.of(usual)
        XCTAssertEqual(page.groups.map { $0.map(\.id) }, RoomTopMenuRules.groups.map { $0.map(\.rawValue) })
        XCTAssertEqual(Set(page.rows.map(\.id)), Set(RoomKey.allCases.map(\.rawValue)))
        XCTAssertEqual(page.rows.map(\.title).filter { $0.hasPrefix("Start ") || $0.hasPrefix("Turn ") }, [])
    }

    func testARowSaysWhyItsKeyIsOffOnlyWhileTheKeysAreOn() {
        let off: [RoomKey: String] = [.mute: "Used by Rectangle"]
        func mute(_ page: RoomsShortcutPage) -> String? { page.rows.first { $0.id == "mute" }?.off }
        XCTAssertEqual(mute(.of(usual, off: off)), "Used by Rectangle")
        XCTAssertNil(mute(.of(usual, off: off, anywhere: false)))
        XCTAssertNil(mute(.of(usual, off: off, voiceOver: true)))
    }

    func testARefusalGoesWithTheFieldThatListens() {
        XCTAssertNil(RoomsShortcutPage.of(usual, refused: "No.").refused)
        XCTAssertEqual(RoomsShortcutPage.of(usual, recording: .chat, refused: "No.").refused, "No.")
    }

    func testAClearedKeyIsSaidAsNone() {
        var map = usual
        map[.faces] = nil
        XCTAssertEqual(RoomsShortcutPage.of(map).rows.first { $0.id == "faces" }?.fieldSpoken, "Faces, anywhere, none")
    }

    func testOnlyKeysWithACommandKeyAreListedElsewhere() {
        XCTAssertEqual(RoomsShortcutLine.rooms.count, RoomKey.allCases.filter(\.hasCommandKey).count)
        XCTAssertFalse(RoomsShortcutLine.rooms.contains { $0.keys.isEmpty })
    }

    func testEachClipLengthShowsItsOwnKeyAndNoneThatDoesNotWork() {
        let shown = RoomBarMenus.clipChoices(RoomActions(), keys: [.clip1: "\u{2303}\u{2325}1", .clip5: "X"])
        XCTAssertEqual(shown.map(\.key), ["\u{2303}\u{2325}1", nil, nil, nil, "X"])
    }

    func testWisprIsSaidOnlyWhenTheKeysCanWakeIt() {
        XCTAssertNotNil(RoomsShortcutPage.of(usual, wispr: true).wisprLine)
        XCTAssertNil(RoomsShortcutPage.of(usual, anywhere: false, wispr: true).wisprLine)
        XCTAssertNil(RoomsShortcutPage.of(usual, voiceOver: true, wispr: true).wisprLine)
    }
}
