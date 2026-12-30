import XCTest

// Spec: studio-recording R65.1
final class SessionRunRulesTests: XCTestCase {
    typealias R = SessionRunRules

    private func press(countdown: Bool = false, saving: Bool = false, stopping: Bool = false, onScreen: Bool = true,
                       recordMode: Bool = false, rolling: Bool = false) -> R.RecordPress {
        R.recordPress(countdownRunning: countdown, saving: saving, stopping: stopping,
                      anythingOnScreen: onScreen, recordMode: recordMode, rolling: rolling)
    }

    func testCountdownWinsOverEverything() {
        XCTAssertEqual(press(countdown: true, saving: true, onScreen: false), .cancelCountdown)
    }

    func testSavingOrStoppingRefuses() {
        XCTAssertEqual(press(saving: true), .refuseStillSaving)
        XCTAssertEqual(press(stopping: true, onScreen: false), .refuseStillSaving)
    }

    func testNothingLiveStartsARecordSession() {
        XCTAssertEqual(press(onScreen: false), .startRecordSession)
    }

    /// A Stage (or Record) start that is still building its picture is a Record-style session already, though the
    /// picture is not up yet: a press then must not read as a meeting's Record (which counts down and rolls a take).
    func testAPressWhileARecordStyleStartBuildsItsPictureDoesNothing() {
        XCTAssertEqual(press(onScreen: true, recordMode: true, rolling: false), .nothing)
        XCTAssertEqual(press(onScreen: true, recordMode: false, rolling: false), .beginMeetingTake)
    }

    func testRecordModeStopsOnlyARollingTake() {
        XCTAssertEqual(press(recordMode: true, rolling: true), .confirmStopTake)
        XCTAssertEqual(press(recordMode: true, rolling: false), .nothing)
    }

    func testMeetingTogglesTheTake() {
        // Spec: studio-recording R99: every stop asks first.
        XCTAssertEqual(press(rolling: true), .confirmStopMeetingTake)
        XCTAssertEqual(press(rolling: false), .beginMeetingTake)
    }

    func testStopRoute() {
        XCTAssertEqual(R.stopRoute(alreadyStopping: true, failed: false, recordMode: true), .ignore)
        XCTAssertEqual(R.stopRoute(alreadyStopping: false, failed: false, recordMode: true), .recordSession)
        XCTAssertEqual(R.stopRoute(alreadyStopping: false, failed: true, recordMode: true), .meeting)
        XCTAssertEqual(R.stopRoute(alreadyStopping: false, failed: false, recordMode: false), .meeting)
    }

    func testRecordTakeGuards() {
        XCTAssertTrue(R.mayBeginRecordTake(recordSessionUp: true, rolling: false, saving: false, stopping: false))
        XCTAssertFalse(R.mayBeginRecordTake(recordSessionUp: false, rolling: false, saving: false, stopping: false))
        XCTAssertFalse(R.mayBeginRecordTake(recordSessionUp: true, rolling: true, saving: false, stopping: false))
        XCTAssertFalse(R.mayBeginRecordTake(recordSessionUp: true, rolling: false, saving: true, stopping: false))
        XCTAssertFalse(R.mayBeginRecordTake(recordSessionUp: true, rolling: false, saving: false, stopping: true))
    }

    func testPauseStep() {
        XCTAssertEqual(R.pauseStep(rolling: true, saving: false, hasRecorder: true, paused: false), .pause)
        XCTAssertEqual(R.pauseStep(rolling: true, saving: false, hasRecorder: true, paused: true), .resume)
        XCTAssertEqual(R.pauseStep(rolling: false, saving: false, hasRecorder: true, paused: false), .none)
        XCTAssertEqual(R.pauseStep(rolling: true, saving: true, hasRecorder: true, paused: false), .none)
        XCTAssertEqual(R.pauseStep(rolling: true, saving: false, hasRecorder: false, paused: false), .none)
    }

    func testWords() {
        XCTAssertEqual(R.savedLine(path: "/a.mp4", marks: 0), "Recording saved: /a.mp4")
        XCTAssertEqual(R.savedLine(path: "/a.mp4", marks: 1), "Recording saved: /a.mp4 (1 clip marked)")
        XCTAssertEqual(R.keptLine(path: "/a.mp4", marks: 3), "Recording kept: /a.mp4 (3 clips marked)")
        XCTAssertEqual(R.savedBody(fileName: "a.mp4", marks: 2, folder: "Documents/Greenroom"), "a.mp4 \u{2014} 2 clips marked.")
        XCTAssertEqual(R.savedBody(fileName: "a.mp4", marks: 1, folder: "Documents/Greenroom"), "a.mp4 \u{2014} 1 clip marked.")
        XCTAssertEqual(R.savedBody(fileName: "a.mp4", marks: 0, folder: "Documents/Greenroom"), "a.mp4 \u{2014} in Documents/Greenroom.")
        XCTAssertEqual(R.plainSavedBody(fileName: "a.mp4", folder: "Documents/Greenroom"), "a.mp4 \u{2014} in Documents/Greenroom.")
    }
}
