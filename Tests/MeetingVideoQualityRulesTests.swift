import XCTest

/// meeting-video-size R8: the low-quality warning.
final class MeetingVideoQualityRulesTests: XCTestCase {
    func testHeldLowOnlyUnderHD() {
        XCTAssertTrue(MeetingVideoQualityRules.isHeldLow(tallestOffered: 480))   // 320x180, 640x480 (every meeting since 2026-11-29)
        XCTAssertTrue(MeetingVideoQualityRules.isHeldLow(tallestOffered: 360))
        XCTAssertFalse(MeetingVideoQualityRules.isHeldLow(tallestOffered: 720))
        XCTAssertFalse(MeetingVideoQualityRules.isHeldLow(tallestOffered: 1080))
        XCTAssertFalse(MeetingVideoQualityRules.isHeldLow(tallestOffered: nil))
        XCTAssertFalse(MeetingVideoQualityRules.isHeldLow(tallestOffered: 0))
    }

    func testWarnsOncePerMeetingOnlyInOne() {
        XCTAssertTrue(MeetingVideoQualityRules.shouldWarn(tallestOffered: 480, inMeeting: true, alreadyWarned: false))
        XCTAssertFalse(MeetingVideoQualityRules.shouldWarn(tallestOffered: 480, inMeeting: true, alreadyWarned: true))
        XCTAssertFalse(MeetingVideoQualityRules.shouldWarn(tallestOffered: 480, inMeeting: false, alreadyWarned: false))
        XCTAssertFalse(MeetingVideoQualityRules.shouldWarn(tallestOffered: 1080, inMeeting: true, alreadyWarned: false))
    }

    func testWordsSayMeetingNotClass() {
        for text in [MeetingVideoQualityRules.title, MeetingVideoQualityRules.detail,
                     MeetingVideoQualityRules.logLine(tallestOffered: 480)] {
            XCTAssertFalse(text.lowercased().contains("class"), text)
        }
    }
}
