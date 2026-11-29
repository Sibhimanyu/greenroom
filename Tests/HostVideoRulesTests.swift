import XCTest
@testable import GreenroomTests

final class HostVideoRulesTests: XCTestCase {
    // Spec: meeting-video-size R6
    func testOnlyAnExplicitTrueNeedsNothing() {
        XCTAssertFalse(HostVideoRules.needsTurningOn(["settings": ["host_video": true]]))
        XCTAssertTrue(HostVideoRules.needsTurningOn(["settings": ["host_video": false]]))
        XCTAssertTrue(HostVideoRules.needsTurningOn(["settings": [:]]))
        XCTAssertTrue(HostVideoRules.needsTurningOn([:]))
    }

    // Spec: meeting-video-size R6
    func testThePatchTouchesOnlyHostVideo() {
        let settings = HostVideoRules.patchBody["settings"] as? [String: Any]
        XCTAssertEqual(HostVideoRules.patchBody.count, 1)
        XCTAssertEqual(settings?.count, 1)
        XCTAssertEqual(settings?["host_video"] as? Bool, true)
    }

    // Spec: meeting-video-size R6
    func testTheMeetingIDComesFromTheStartsDigits() {
        XCTAssertEqual(HostVideoRules.meetingID("84712345678"), 84712345678)
        XCTAssertEqual(HostVideoRules.meetingID("847 1234 5678"), 84712345678)
        XCTAssertNil(HostVideoRules.meetingID(""))
        XCTAssertNil(HostVideoRules.meetingID("abc"))
    }
}
