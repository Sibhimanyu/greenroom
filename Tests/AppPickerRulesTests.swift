import XCTest
@testable import GreenroomTests

final class AppPickerRulesTests: XCTestCase {
    private let pin = "browser"

    private func e(_ name: String, running: Bool = false, id: String? = nil) -> AppPickerEntry {
        AppPickerEntry(id: id ?? name, name: name, isRunning: running)
    }

    private var sample: [AppPickerEntry] {
        [e("Greenroom Browser", id: "browser"), e("Zed"), e("Safari", running: true), e("Écran"),
         e("Microsoft Edge", running: true), e("Notes"), e("Arc", running: true), e("Marcus"), e("Calculator")]
    }

    func testSectionsPinnedThenRunningThenAll() {
        let s = AppPickerRules.sections(sample, pinnedID: pin, query: "")
        XCTAssertFalse(s.searching)
        XCTAssertEqual(s.pinned, ["browser"])
        XCTAssertEqual(s.running, ["Arc", "Microsoft Edge", "Safari"])
        XCTAssertEqual(s.all, ["Calculator", "Écran", "Marcus", "Notes", "Zed"])
    }

    func testNoDuplicatesAcrossSections() {
        let s = AppPickerRules.sections(sample + [e("Safari", running: true)], pinnedID: pin, query: "")
        XCTAssertEqual(s.flat.count, Set(s.flat).count)
        XCTAssertEqual(s.flat.count, 9)
    }

    func testRunningPinnedStaysOnlyInPinned() {
        let s = AppPickerRules.sections([e("Greenroom Browser", running: true, id: "browser"), e("Zed")], pinnedID: pin, query: "")
        XCTAssertEqual(s.pinned, ["browser"])
        XCTAssertEqual(s.running, [])
        XCTAssertEqual(s.all, ["Zed"])
    }

    func testMissingPinnedIsSimplyAbsent() {
        let s = AppPickerRules.sections([e("Zed")], pinnedID: pin, query: " ")
        XCTAssertEqual(s.pinned, [])
        XCTAssertEqual(s.all, ["Zed"])
    }

    func testSearchIsCaseAndDiacriticInsensitive() {
        let s = AppPickerRules.sections(sample, pinnedID: pin, query: " ECRAN ")
        XCTAssertTrue(s.searching)
        XCTAssertEqual(s.flat, ["Écran"])
    }

    func testSearchRanksNameStartThenWordStartThenContains() {
        let apps = [e("Marcus"), e("Microsoft Edge"), e("Arc"), e("Search Arcade"), e("Parcel")]
        XCTAssertEqual(AppPickerRules.sections(apps, pinnedID: pin, query: "arc").flat,
                       ["Arc", "Search Arcade", "Marcus", "Parcel"])
        XCTAssertEqual(AppPickerRules.sections(apps, pinnedID: pin, query: "e").flat,
                       ["Microsoft Edge", "Parcel", "Search Arcade"])
    }

    func testSearchTiesAreAlphabeticalAndIgnoreSections() {
        let apps = [e("Notes", running: true), e("Notion"), e("Greenroom Browser", id: "browser"), e("Nova")]
        let s = AppPickerRules.sections(apps, pinnedID: pin, query: "no")
        XCTAssertEqual(s.pinned, [])
        XCTAssertEqual(s.running, [])
        XCTAssertEqual(s.flat, ["Notes", "Notion", "Nova"])
        XCTAssertEqual(AppPickerRules.sections(apps, pinnedID: pin, query: "green").flat, ["browser"])
    }

    func testNoMatch() {
        let s = AppPickerRules.sections(sample, pinnedID: pin, query: "qqq")
        XCTAssertTrue(s.searching)
        XCTAssertTrue(s.flat.isEmpty)
    }

    func testMoveClampsAndStartsAtEnds() {
        XCTAssertNil(AppPickerRules.move(from: nil, by: 1, count: 0))
        XCTAssertEqual(AppPickerRules.move(from: nil, by: 1, count: 3), 0)
        XCTAssertEqual(AppPickerRules.move(from: nil, by: -1, count: 3), 2)
        XCTAssertEqual(AppPickerRules.move(from: 0, by: -1, count: 3), 0)
        XCTAssertEqual(AppPickerRules.move(from: 2, by: 1, count: 3), 2)
        XCTAssertEqual(AppPickerRules.move(from: 1, by: 1, count: 3), 2)
    }

    func testShrunkenIconSize() {
        XCTAssertEqual(AppPickerRules.iconPixels, 32)
    }
}
