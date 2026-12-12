import XCTest

/// Spec: studio-recording R30, the state audit: trivial states thought through (nothing shown that cannot apply,
/// no dead ends, nothing leaking between meetings).
final class StateAuditSettingsTests: XCTestCase {
    // MARK: R30.13 the Mic pop-out's recording switches

    // Spec: studio-recording R30.13
    func testTheMicRecordingSectionIsMeetingOnlyAndNotesWhenItAppliesDuringATake() {
        typealias R = MicPanelRules
        XCTAssertEqual(R.recordingSection(isRecordMode: true, takeRunning: false), .init(shows: false, caption: nil))
        XCTAssertEqual(R.recordingSection(isRecordMode: true, takeRunning: true), .init(shows: false, caption: nil),
                       "a Record session has no meeting: no row applies")
        XCTAssertEqual(R.recordingSection(isRecordMode: false, takeRunning: false), .init(shows: true, caption: nil))
        XCTAssertEqual(R.recordingSection(isRecordMode: false, takeRunning: true),
                       .init(shows: true, caption: "Applies from the next recording"))
    }

    // MARK: R30 lower list: one wording for no microphone

    // Spec: studio-recording R30 (lower list)
    func testNoMicrophoneHasOneWording() {
        typealias R = MicPanelRules
        XCTAssertEqual(R.noMicrophone, "No microphone")
        XCTAssertEqual(MicBarRules.caption(face: .noMicrophone, deviceName: ""), "No microphone")
        XCTAssertEqual(R.deviceName(picked: nil, system: nil, anyMicrophone: false), "No microphone")
        XCTAssertEqual(R.deviceName(picked: nil, system: "MacBook Pro Microphone", anyMicrophone: true), "MacBook Pro Microphone")
        XCTAssertEqual(R.deviceName(picked: "Yeti", system: "MacBook Pro Microphone", anyMicrophone: true), "Yeti")
        XCTAssertEqual(R.deviceName(picked: nil, system: nil, anyMicrophone: true), "System default")
    }

    // MARK: R30.19, R30.20

    // Spec: studio-recording R30.19
    func testTheAutoRecordCaptionSaysItResetsAtLaunch() {
        XCTAssertEqual(LaunchDefaults.autoRecordCaption, "Turns off each time Greenroom opens.")
    }
}
