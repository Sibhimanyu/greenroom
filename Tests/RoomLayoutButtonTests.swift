import AppKit
import XCTest

/// The layouts as small buttons (plans/rooms/briefs/jan-2-small-layout-buttons.md): how they stand, that no
/// ready-made name is cut, that every place draws the one component, and that the people are listed by name.
final class RoomLayoutButtonTests: XCTestCase {
    private typealias R = RoomLayoutButtonRules
    /// The docked panel's 368 less its two paddings of 12 and 4 a side.
    private let docked: CGFloat = 336
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private static let font: NSFont = {
        let url = root.appendingPathComponent("App/UI/Rooms/Resources/mona-sans.woff2")
        let all = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as! [CTFontDescriptor]
        let heavy = CTFontDescriptorCreateCopyWithAttributes(
            all[0], [kCTFontVariationAttribute: [0x77676874: 600]] as CFDictionary)
        return CTFontCreateWithFontDescriptor(heavy, 14, nil) as NSFont
    }()

    private func name(_ title: String) -> CGFloat {
        (title as NSString).size(withAttributes: [.font: Self.font]).width.rounded(.up)
    }

    func testTwoColumnsAtTheDockedWidth() {
        XCTAssertEqual(R.columns(docked), 2)
        XCTAssertEqual(R.columns(280), 1)
        XCTAssertGreaterThanOrEqual(R.columns(700), 3)
        XCTAssertEqual(R.columns(4000), R.most)
        let places = R.places(Array(repeating: 0, count: 9), width: docked)
        XCTAssertEqual(places.map(\.height), Array(repeating: 40, count: 9))
        XCTAssertEqual(R.height(Array(repeating: 0, count: 9), width: docked), 5 * 40 + 4 * 6)
    }

    func testNoReadyMadeNameIsCutAtTheDockedWidth() {
        let recording = (RoomRecordingViewRules.cards(screen: true) + RoomRecordingViewRules.soloCards()).map(\.title)
        let audience = RoomAudienceLayouts.presets.map(\.title) + ["Auto"]
        let mine = RoomMinePreset.allCases.map(\.title)
        let followers = [RoomAudienceLayouts.sameAsAudience, RoomAudienceLayouts.sameAsRecording]
        for (titles, sign) in [(recording + audience + mine, false), (followers, true),
                               ([RoomRecordingNext.onePerson], true)] {
            for title in titles {
                let need = R.need(name: name(title), sign: sign)
                let place = R.places([need], width: docked)[0]
                XCTAssertGreaterThanOrEqual(place.width, need, title)
                // The everyday ones stand two in a row.
                if recording.contains(title) { XCTAssertLessThanOrEqual(need, R.cell(docked), title) }
            }
        }
    }

    func testAWideNameTakesARowAndLeavesNoHole() {
        let cell = R.cell(docked)
        let places = R.places([0, cell + 40, 0, 0], width: docked)
        XCTAssertEqual(places.map(\.minY), [0, 46, 92, 92])
        XCTAssertEqual(places.map(\.width), [docked, docked, cell, cell], "the one left alone fills its row")
    }

    /// One component everywhere, and what is on and next is said as well as coloured.
    func testEveryPlaceDrawsTheSameButtons() throws {
        func text(_ file: String) throws -> String {
            try String(contentsOf: Self.root.appendingPathComponent("App/UI/Rooms/\(file).swift"), encoding: .utf8)
        }
        for file in ["Recording/RoomRecordingPanel", "People/AudiencePanel", "People/DisplaysPanel",
                     "After/RoomSettingsAudience", "After/RoomSettingsView", "After/RoomSettingsPeopleSee"] {
            let source = try text(file)
            XCTAssertTrue(source.contains("RoomLayoutChoices(tiles:"), file)
            XCTAssertFalse(source.contains("RoomsTileFace"), file)
        }
        XCTAssertTrue(try text("Recording/RoomLayoutChooser").contains("RoomsLayoutButtons(tiles:"))
        let button = try text("Kit/RoomsLayoutButtons")
        XCTAssertTrue(button.contains(".accessibilityValue(tile.state ?? \"\")"))
        XCTAssertTrue(button.contains(".isSelected"))
        XCTAssertTrue(try text("Recording/RoomRecordingPanel").contains("made.state = "))
    }

    func testPeopleAreByNameWhoeverTalks() {
        func listed(talking: UInt32) -> [String] {
            let names = ["Sam 10", "omar", "Élodie", "Sam 2", "Eve", "Anita", "Anita"]
            let people = names.enumerated().map {
                RoomRecordingNextShown.Person(id: UInt32($0.offset + 1), name: $0.element,
                                              talking: UInt32($0.offset + 1) == talking)
            }
            return RoomRecordingNext.ordered(people.reversed()).map { "\($0.name) \($0.id)" }
        }
        let expected = ["Anita 6", "Anita 7", "Élodie 3", "Eve 5", "omar 2", "Sam 2 4", "Sam 10 1"]
        for talker in 0...7 { XCTAssertEqual(listed(talking: UInt32(talker)), expected) }
        XCTAssertEqual(RoomRecordingNext.onePerson, "Pick a person")
        XCTAssertEqual(RoomRecordingViewRules.onePerson, "Pick a person")
    }
}
