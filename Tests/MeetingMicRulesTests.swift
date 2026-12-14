import XCTest

// Spec: studio-recording R98.1
/// The microphone is one choice: the one the recorder, the meeting and the shared-sound route all follow, whichever
/// control it was picked from, and whenever (mid-meeting too).
final class MeetingMicRulesTests: XCTestCase {

    // A pick mid-meeting reaches Zoom. `isRunning` is only true while a Start is under way, so the meeting being live
    // must count too (the pick used to reach Zoom only during the Start).
    func testAPickReachesTheMeetingWhileItIsLiveOrStarting() {
        XCTAssertTrue(MeetingMicRules.appliesToMeeting(starting: true, live: false, clientReady: true))
        XCTAssertTrue(MeetingMicRules.appliesToMeeting(starting: false, live: true, clientReady: true))
    }

    func testNoMeetingMeansNothingToTell() {
        XCTAssertFalse(MeetingMicRules.appliesToMeeting(starting: false, live: false, clientReady: true))
        XCTAssertFalse(MeetingMicRules.appliesToMeeting(starting: false, live: true, clientReady: false))
    }

    // The meeting toolbar picks from Zoom's list; the recorder reads the same device by its own id.
    private let mics: [(id: String, name: String)] = [("BuiltIn", "MacBook Pro Microphone"), ("USB-1", "Studio Mic")]

    func testAZoomPickMapsToTheDeviceByIdFirst() {
        XCTAssertEqual(MeetingMicRules.localUID(forPickedID: "USB-1", name: "whatever", among: mics), "USB-1")
    }

    func testAZoomPickMapsByNameWhenTheIdsDiffer() {
        XCTAssertEqual(MeetingMicRules.localUID(forPickedID: "zoom-7", name: "Studio Mic", among: mics), "USB-1")
    }

    func testAnUnknownPickChangesNothingLocally() {
        XCTAssertNil(MeetingMicRules.localUID(forPickedID: "zoom-9", name: "Virtual Cable", among: mics))
        XCTAssertNil(MeetingMicRules.localUID(forPickedID: "", name: "", among: mics))
    }
}
