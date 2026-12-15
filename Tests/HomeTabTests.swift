import XCTest

/// R107: one Meeting tab (new, personal room, scheduled) and Record.
final class HomeTabTests: XCTestCase {
    func testTwoTabsMeetingThenRecord() {
        XCTAssertEqual(HomeTab.allCases, [.meeting, .record, .stage])
        XCTAssertEqual(HomeTab.allCases.map(\.label), ["Meeting", "Record", "Stage"])
    }

    func testNewAndScheduledAreBothTheMeetingTab() {
        XCTAssertEqual(MeetingMode.create.tab, .meeting)
        XCTAssertEqual(MeetingMode.join.tab, .meeting)
        XCTAssertEqual(MeetingMode.record.tab, .record)
        XCTAssertEqual(MeetingMode.stage.tab, .stage)
    }

    func testMeetingTabReturnsToTheLastKindOfMeeting() {
        XCTAssertEqual(HomeTab.meeting.mode(lastMeeting: .join), .join)
        XCTAssertEqual(HomeTab.meeting.mode(lastMeeting: .create), .create)
        XCTAssertEqual(HomeTab.meeting.mode(lastMeeting: .record), .create, "none picked yet: a new meeting")
        XCTAssertEqual(HomeTab.record.mode(lastMeeting: .join), .record)
        XCTAssertEqual(HomeTab.meeting.mode(lastMeeting: .stage), .create)
        XCTAssertEqual(HomeTab.stage.mode(lastMeeting: .join), .stage)
    }
}
