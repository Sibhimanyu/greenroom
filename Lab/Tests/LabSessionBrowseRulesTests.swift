import XCTest

final class LabSessionBrowseRulesTests: XCTestCase {
    func testLength() {
        XCTAssertNil(LabSessionBrowseRules.lengthWords(seconds: nil))
        XCTAssertNil(LabSessionBrowseRules.lengthWords(seconds: 0))
        XCTAssertEqual(LabSessionBrowseRules.lengthWords(seconds: 30), "under a minute")
        XCTAssertEqual(LabSessionBrowseRules.lengthWords(seconds: 41 * 60 + 5), "41 min")
        XCTAssertEqual(LabSessionBrowseRules.lengthWords(seconds: 3900), "1 h 05 min")
    }

    func testSubtitle() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let d = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 9, minute: 5))!
        XCTAssertEqual(LabSessionBrowseRules.subtitle(date: d, seconds: 2460, calendar: cal), "22 Dec 2026, 9:05\u{00A0}AM \u{00B7} 41 min")
        XCTAssertEqual(LabSessionBrowseRules.subtitle(date: d, seconds: nil, calendar: cal), "22 Dec 2026, 9:05\u{00A0}AM")
    }

    func testSearchMatchesNameTesterOrNote() {
        let m = { (q: String) in LabSessionBrowseRules.matches(query: q, title: "Refund flow study", testers: ["Ana", "Ravi"], notes: "hesitated over the Orders menu") }
        XCTAssertTrue(m(""))
        XCTAssertTrue(m("refund"))
        XCTAssertTrue(m("RAVI"))
        XCTAssertTrue(m("orders menu"))
        XCTAssertTrue(m("ana refund"), "every word, anywhere")
        XCTAssertFalse(m("checkout"))
        XCTAssertFalse(m("ana checkout"))
    }

    func testMosaic() {
        XCTAssertEqual([1, 2, 3, 4].map { LabSessionBrowseRules.mosaicCount(devices: $0) }, [1, 2, 4, 4])
        XCTAssertEqual(LabSessionBrowseRules.mosaicCount(devices: 0), 1)
        XCTAssertTrue(LabSessionBrowseRules.noResults(query: "zzz").contains("zzz"))
    }
}
