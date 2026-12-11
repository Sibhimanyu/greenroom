import XCTest

/// When the recorder's microphone starts, retries, follows a device and gives up.
/// Pure decisions only; the Core Audio and capture plumbing is checked live.
final class MicRulesTests: XCTestCase {
    func testStartsWhenNeededConfiguredAndNotRunning() {
        XCTAssertTrue(MicRules.shouldStart(needed: true, configured: true, running: false))
        XCTAssertFalse(MicRules.shouldStart(needed: true, configured: true, running: true))
        XCTAssertFalse(MicRules.shouldStart(needed: false, configured: true, running: false))
        XCTAssertFalse(MicRules.shouldStart(needed: true, configured: false, running: false))
    }

    func testStopsWhenNoLongerNeeded() {
        XCTAssertTrue(MicRules.shouldStop(needed: false, running: true))
        XCTAssertFalse(MicRules.shouldStop(needed: true, running: true))
        XCTAssertFalse(MicRules.shouldStop(needed: false, running: false))
    }

    func testFailedStartsDoNotLatch() {
        XCTAssertTrue(MicRules.outcome(.running("Studio Mic")).isRunning)
        XCTAssertFalse(MicRules.outcome(.denied).isRunning)
        XCTAssertFalse(MicRules.outcome(.noDevice).isRunning)
        XCTAssertFalse(MicRules.outcome(.failed("x")).isRunning)
    }

    func testOutcomeStates() {
        XCTAssertEqual(MicRules.outcome(.running("Studio Mic")).state, .running(deviceName: "Studio Mic"))
        XCTAssertEqual(MicRules.outcome(.denied).state, .noPermission)
        XCTAssertEqual(MicRules.outcome(.noDevice).state, .noDevice)
        XCTAssertEqual(MicRules.outcome(.failed("boom")).state, .failed(reason: "boom"))
    }

    func testPollsOnlyWhileNeededConfiguredAndNotRunning() {
        XCTAssertTrue(MicRules.shouldPoll(needed: true, configured: true, running: false))
        XCTAssertFalse(MicRules.shouldPoll(needed: true, configured: true, running: true))
        XCTAssertFalse(MicRules.shouldPoll(needed: false, configured: true, running: false))
        XCTAssertFalse(MicRules.shouldPoll(needed: true, configured: false, running: false))
    }

    func testRetryWaitsForPermissionWhenItWasTheProblem() {
        XCTAssertFalse(MicRules.retryDue(state: .noPermission, auth: .denied))
        XCTAssertFalse(MicRules.retryDue(state: .noPermission, auth: .notDetermined))
        XCTAssertTrue(MicRules.retryDue(state: .noPermission, auth: .authorized))
    }

    func testRetryOtherFailuresOnlyWithPermission() {
        XCTAssertTrue(MicRules.retryDue(state: .noDevice, auth: .authorized))
        XCTAssertTrue(MicRules.retryDue(state: .failed(reason: "x"), auth: .authorized))
        XCTAssertFalse(MicRules.retryDue(state: .noDevice, auth: .denied))
        XCTAssertTrue(MicRules.retryDue(state: .off, auth: .authorized))
    }

    func testRetryBacksOffWhileFailedWithPermission() {
        let failed = MicState.failed(reason: "x")
        XCTAssertEqual(MicRules.retryDelay(failures: 0), 0)
        XCTAssertEqual(MicRules.retryDelay(failures: 1), 2)
        XCTAssertEqual(MicRules.retryDelay(failures: 2), 4)
        XCTAssertEqual(MicRules.retryDelay(failures: 3), 8)
        XCTAssertEqual(MicRules.retryDelay(failures: 4), 16)
        XCTAssertEqual(MicRules.retryDelay(failures: 5), 30)
        XCTAssertEqual(MicRules.retryDelay(failures: 500), 30)
        XCTAssertFalse(MicRules.retryDue(state: failed, auth: .authorized, failures: 3, sinceLastAttempt: 7))
        XCTAssertTrue(MicRules.retryDue(state: failed, auth: .authorized, failures: 3, sinceLastAttempt: 8))
        XCTAssertFalse(MicRules.retryDue(state: failed, auth: .denied, failures: 3, sinceLastAttempt: 100))
    }

    func testPermissionArrivingRetriesPromptlyDespiteBackoff() {
        XCTAssertTrue(MicRules.retryDue(state: .noPermission, auth: .authorized, failures: 6, sinceLastAttempt: 0))
        XCTAssertTrue(MicRules.retryDue(state: .noDevice, auth: .authorized, failures: 6, sinceLastAttempt: 0))
    }

    func testEffectiveUIDFallsBackToSystemDefault() {
        XCTAssertEqual(MicRules.effectiveUID(chosen: "abc", fellBack: false), "abc")
        XCTAssertEqual(MicRules.effectiveUID(chosen: "abc", fellBack: true), "")
        XCTAssertEqual(MicRules.effectiveUID(chosen: "", fellBack: false), "")
        XCTAssertNil(MicRules.effectiveUID(chosen: nil, fellBack: true))
    }

    func testLossOfChosenMicFallsBackOnce() {
        XCTAssertEqual(MicRules.lossResponse(chosen: "abc", fellBack: false), .useSystemDefault)
        XCTAssertEqual(MicRules.lossResponse(chosen: "abc", fellBack: true), .giveUp)
        XCTAssertEqual(MicRules.lossResponse(chosen: "", fellBack: false), .useSystemDefault)
        XCTAssertEqual(MicRules.lossResponse(chosen: nil, fellBack: false), .giveUp)
    }

    func testDefaultChangeMattersOnlyWhenFollowingDefault() {
        XCTAssertTrue(MicRules.followsDefault(effectiveUID: ""))
        XCTAssertFalse(MicRules.followsDefault(effectiveUID: "abc"))
        XCTAssertFalse(MicRules.followsDefault(effectiveUID: nil))
    }

    func testTakeStartRestartsWhenDefaultMoved() {
        XCTAssertTrue(MicRules.restartAtTakeStart(effectiveUID: "", activeDeviceUID: "old", defaultUID: "new"))
        XCTAssertFalse(MicRules.restartAtTakeStart(effectiveUID: "", activeDeviceUID: "same", defaultUID: "same"))
        XCTAssertFalse(MicRules.restartAtTakeStart(effectiveUID: "abc", activeDeviceUID: "abc", defaultUID: "new"))
        XCTAssertFalse(MicRules.restartAtTakeStart(effectiveUID: "", activeDeviceUID: nil, defaultUID: "new"))
    }

    func testDeviceChangeRestartsOnlyAChangedUID() {
        XCTAssertTrue(MicRules.deviceChangeNeedsRestart(old: "", new: "abc"))
        XCTAssertFalse(MicRules.deviceChangeNeedsRestart(old: "abc", new: "abc"))
        XCTAssertTrue(MicRules.deviceChangeNeedsRestart(old: nil, new: ""))
    }

    func testStateLogLines() {
        XCTAssertEqual(MicRules.logLine(for: .noPermission),
                       "Microphone permission is off, so recordings and clips have no sound.")
        XCTAssertEqual(MicRules.logLine(for: .running(deviceName: "Studio Mic")), "Microphone: Studio Mic.")
    }
}
