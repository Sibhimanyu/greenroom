import XCTest

/// Times of day are 12-hour everywhere.
final class LabTimeTests: XCTestCase {
    func testMidnightNoonAndADaysEnd() {
        XCTAssertEqual(LabTime.words(minutes: 0), "12:00\u{00A0}AM")
        XCTAssertEqual(LabTime.words(minutes: 12 * 60), "12:00\u{00A0}PM")
        XCTAssertEqual(LabTime.words(minutes: 20 * 60), "8:00\u{00A0}PM")
        XCTAssertEqual(LabTime.words(minutes: 9 * 60 + 5), "9:05\u{00A0}AM")
        XCTAssertEqual(LabTime.words(minutes: 23 * 60 + 58), "11:58\u{00A0}PM")
        XCTAssertEqual(LabTime.words(minutes: 23 * 60 + 59), "midnight")
        XCTAssertEqual(LabTime.words(minutes: 24 * 60), "midnight")
        XCTAssertEqual(LabTime.words(minutes: 0, end: true), "midnight")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let noon = Date(timeIntervalSince1970: 1_799_323_200)
        XCTAssertEqual(LabTime.words(noon, calendar: utc), "12:00\u{00A0}PM")
        XCTAssertEqual(LabTime.fileWords(noon, calendar: utc), "12.00 PM")
    }
}
