import XCTest

/// The words under Home's rows (docs/specs/meeting-setup.md R3.2, R4.3). The saved values are app-wide, so no line
/// names a workspace (layouts-builder R50).
final class MeetingSetupLineTests: XCTestCase {

    // Spec: layouts-builder R50.2
    func testNoMeetingSaysSaved() {
        XCTAssertEqual(MeetingSetupLine.home(sessionUp: false, forThisMeeting: false), "Saved")
    }

    // Spec: meeting-setup R3.2
    func testNoMeetingNeverSaysOnlyForThisMeeting() {
        // A change cannot be in effect with no meeting up, but even if asked, the line says it is saved.
        XCTAssertEqual(MeetingSetupLine.home(sessionUp: false, forThisMeeting: true), "Saved")
    }

    // Spec: meeting-setup R4.3
    func testMeetingWithAChangeSaysForThisMeeting() {
        XCTAssertEqual(MeetingSetupLine.home(sessionUp: true, forThisMeeting: true), "For this meeting")
    }

    // Spec: meeting-setup R4.3: a Record session says recording; a meeting keeps its wording.
    func testARecordSessionSaysForThisRecording() {
        XCTAssertEqual(MeetingSetupLine.home(sessionUp: true, forThisMeeting: true, recording: true), "For this recording")
        XCTAssertEqual(MeetingSetupLine.home(sessionUp: true, forThisMeeting: false, recording: true), "From your saved choice")
        XCTAssertEqual(MeetingSetupLine.home(sessionUp: false, forThisMeeting: true, recording: true), "Saved")
        XCTAssertEqual(MeetingSetupLine.home(sessionUp: true, forThisMeeting: true, recording: false), "For this meeting")
    }

    // Spec: meeting-setup R4.3
    func testMeetingWithNoChangeSaysWhereTheValueComesFrom() {
        XCTAssertEqual(MeetingSetupLine.home(sessionUp: true, forThisMeeting: false), "From your saved choice")
    }

    // Spec: layouts-builder R50.2: no line names a workspace.
    func testNeverNamesAWorkspaceOrSaysClass() {
        for up in [false, true] {
            for changed in [false, true] {
                let line = MeetingSetupLine.home(sessionUp: up, forThisMeeting: changed).lowercased()
                XCTAssertFalse(line.contains("class"))
                XCTAssertFalse(line.contains("workspace"))
                XCTAssertFalse(line.contains("layout"))
            }
        }
    }
}
