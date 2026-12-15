import XCTest

// Spec: studio-recording R17.3; session-phase follow-up
// A meeting's Start sequence through MeetingStart's interface, with a fake host and the real plan and SessionPhase:
// the happy path's order, each step failing and what is unwound, cancel and quit while starting, and a start refused.

private struct Boom: LocalizedError { var errorDescription: String? { "boom" } }

@MainActor
private final class FakeMeetingHost: MeetingStartHost {
    typealias Meeting = String
    typealias Fix = String

    var phase = SessionPhase()
    var calls: [String] = []
    var lines: [String] = []

    var startMode: MeetingStartRules.Mode = .create
    var refusal: MeetingStartRules.Refusal?
    var arranges = true
    var autoRecord = false
    var guestJoinPresent = false
    var isInMeeting = true
    var isRecording = false
    var placementFinished = true
    var displayChanged = false
    var proofs: [(rolling: Bool, firstFrameWritten: Bool)] = [(true, true)]
    var startInBar = true

    /// Which step throws, by name.
    var failAt: String?
    /// When set, `hostMeeting` waits for `release()`.
    var holdMeeting = false
    private var waiter: CheckedContinuation<Void, Never>?

    var refusalFacts: MeetingStartRules.Facts {
        .init(mode: startMode, isGuestJoin: guestJoinPresent, sdkReady: refusal != .sdkNotReady,
              routeUsesGreenroomApp: true, needsMorePermission: false, hostingReady: refusal != .cannotCreate,
              hasMeetingNumber: true)
    }
    var planInputs: (arranges: Bool, autoRecord: Bool) { (arranges, autoRecord) }
    var recordingProof: (rolling: Bool, firstFrameWritten: Bool) {
        proofs.count > 1 ? proofs.removeFirst() : proofs[0]
    }
    var isStartInBar: Bool { startInBar }

    func apply(_ event: SessionPhase.Event) { phase.apply(event) }
    func log(_ line: String) { lines.append(line); calls.append("log:\(line)") }
    private func note(_ s: String) { calls.append(s) }
    private func maybeFail(_ name: String) throws { if failAt == name { throw Boom() } }
    func release() { waiter?.resume(); waiter = nil }

    func loadSecretsIfNeeded() { note("secrets") }
    func startRecordingFlow() { note("recordFlow") }
    func refuseStart(_ refusal: MeetingStartRules.Refusal) { note("refuse:\(refusal)") }
    func announceRoute() { note("route") }
    func surfaceOwnerStartBegan() { note("surfaceBegan") }
    func chooseLayout() { note("layout") }
    func nameSessionFolder() { note("folderName") }
    func showStartOnIsland() { note("island") }

    func markStep(_ step: StartStep, _ state: StartStepState) { note("mark:\(step):\(state)") }
    func openWorkspaceApps() { note("apps") }
    func runMeetingPipeline() async throws { note("picture"); try maybeFail("picture") }
    func prepareMeeting() async throws -> String? { note("prepare"); return startMode == .create ? "123" : nil }
    func prefetchSDKAuth() async { note("prefetch") }
    func installPictureOutputs() { note("pictureUp") }
    func ensureZoomLocalRecording() async { note("localRecording") }
    func ensureHostVideo(for meeting: String) async { note("hostVideo:\(meeting)") }
    func hostMeeting(_ meeting: String) async throws {
        note("host:\(meeting)")
        if holdMeeting { await withCheckedContinuation { waiter = $0 } }
        try maybeFail("meeting")
    }
    func joinByLink() async throws { note("joinLink"); try maybeFail("meeting") }
    func joinByNumber() async throws { note("joinNumber"); try maybeFail("meeting") }
    func noteHostedStartOutcome() { note("outcome") }
    func wentLive() { note("live") }
    func startCuesIfEnabled() { note("cues") }
    func startAutoRecording() { note("autoRecord") }
    func showRecordingProofFailure(_ words: String) { note("toast") }
    func finishReadiness(liveConfirmed: Bool) { note("finishReadiness:\(liveConfirmed)") }
    func takeDisplayChangedDuringStart() -> Bool { let was = displayChanged; displayChanged = false; return was }
    func openMissingWindowsAfterDisplayChange() { note("openMissing") }

    func explainFailure(_ error: Error) -> (message: String, fix: String?) {
        note("explain"); return (error.localizedDescription, "fix")
    }
    func failReadiness(_ message: String, fix: String?) { note("failReadiness:\(message):\(fix ?? "-")") }
    func notifyStartFailed(_ message: String) { note("notify") }
    func mainWindowStartFailed() { note("windowFailed") }

    func stopRecordingSession() { note("stopRecordSession") }
    func clearStartBar(restoringHome: Bool) { note("clearBar:home=\(restoringHome)") }
    func disarmExit() { note("disarmExit") }
    func forgetSessionFolder() { note("forgetFolder") }
    func cancelCountdown() { note("cancelCountdown") }
    func releaseSurfaceOwner() { note("releaseSurface") }
    func abandonPendingZoomCallbacks() { note("abandonCallbacks") }
    func stopCuesAtEnd() { note("stopCues") }
    func closeMeetingChrome(fade: Bool) { note("closeChrome:fade=\(fade)") }
    func closeWorkspaceApps() async { note("closeApps") }
    func stopFollowLoop() { note("stopFollow") }
    func clearIsland() { note("clearIsland") }
    func letGoOfTheMeetingPicture(closingMeetingWindow: Bool) { note("letGo:window=\(closingMeetingWindow)") }
    func pauseBeforeLeaving() async { note("pause") }
    func leaveAndEndMeeting() { note("leave") }
    func finishTapeInBackground() { note("finishTape") }
    func tearDownThePicture() async { note("tearDownStage") }
    func resetForNextStart(keepingJoin: Bool) { note("reset:keepJoin=\(keepingJoin)") }
    func resumePreview() { note("resumePreview") }
    func showMainWindowAgain() { note("showMain") }
    func presentOutcome() { note("present") }
}

@MainActor
final class MeetingStartTests: XCTestCase {

    private func make(_ configure: (FakeMeetingHost) -> Void = { _ in }) -> (FakeMeetingHost, MeetingStart<FakeMeetingHost>) {
        let host = FakeMeetingHost()
        configure(host)
        return (host, MeetingStart(host: host))
    }

    private func started(_ host: FakeMeetingHost, _ start: MeetingStart<FakeMeetingHost>) async {
        start.begin()
        await start.startTask?.value
    }

    // MARK: Happy path

    func testAHostStartRunsEveryStepInOrder() async {
        let (host, start) = make { $0.autoRecord = true }
        await started(host, start)
        XCTAssertEqual(host.calls, [
            "secrets", "route", "surfaceBegan", "layout", "folderName", "island",
            "apps",
            "mark:camera:active", "picture", "mark:camera:done", "pictureUp", "prepare", "prefetch",
            "localRecording",
            "mark:creating:active", "mark:creating:done", "hostVideo:123", "mark:meeting:active", "host:123",
            "mark:meeting:done", "outcome",
            "live", "cues",
            "mark:recording:active", "autoRecord", "mark:recording:done",
            "mark:tiling:done",
            "finishReadiness:true",
        ])
        XCTAssertFalse(host.phase.isStopping)
    }

    func testAGuestJoinSkipsTheHostSettingAndTheOutcomeNote() async {
        let (host, start) = make { $0.startMode = .join; $0.guestJoinPresent = true }
        await started(host, start)
        XCTAssertTrue(host.calls.contains("joinLink"))
        XCTAssertFalse(host.calls.contains("localRecording"))
        XCTAssertFalse(host.calls.contains("outcome"))
    }

    func testAScheduledJoinGoesByNumber() async {
        let (host, start) = make { $0.startMode = .join }
        await started(host, start)
        XCTAssertTrue(host.calls.contains("joinNumber"))
        XCTAssertTrue(host.calls.contains("outcome"))
    }

    func testNothingArrangedMarksTilingSkipped() async {
        let (host, start) = make { $0.arranges = false }
        await started(host, start)
        XCTAssertTrue(host.calls.contains("mark:tiling:skipped"))
    }

    func testTilingThatDidNotFinishIsMarkedFailedButTheStartStaysLive() async {
        let (host, start) = make { $0.placementFinished = false }
        await started(host, start)
        XCTAssertTrue(host.calls.contains("mark:tiling:failed"))
        XCTAssertFalse(host.calls.contains("notify"))
        XCTAssertTrue(host.calls.contains("finishReadiness:true"))
    }

    func testARecordingWithAFrameInTheFileMarksTheStepDone() async {
        let (host, start) = make { $0.autoRecord = true; $0.proofs = [(true, false), (true, true)] }
        await started(host, start)
        XCTAssertTrue(host.calls.contains("mark:recording:done"))
        XCTAssertFalse(host.calls.contains("toast"))
    }

    func testAutoRecordIsSkippedWhenAlreadyRecording() async {
        let (host, start) = make { $0.autoRecord = true; $0.isRecording = true }
        await started(host, start)
        XCTAssertTrue(host.calls.contains("mark:recording:skipped"))
        XCTAssertFalse(host.calls.contains("autoRecord"))
    }

    func testADisplayChangeDuringTheStartSnapsAtTheEnd() async {
        let (host, start) = make { $0.displayChanged = true }
        await started(host, start)
        XCTAssertEqual(host.calls.last, "openMissing")
    }

    func testNoSnapWhenNothingIsArranged() async {
        let (host, start) = make { $0.displayChanged = true; $0.arranges = false }
        await started(host, start)
        XCTAssertFalse(host.calls.contains("openMissing"))
    }

    // MARK: Refused and routed

    func testAStartTheReadinessRefusesRunsNoStep() async {
        let (host, start) = make { $0.refusal = .sdkNotReady }
        await started(host, start)
        XCTAssertEqual(host.calls, ["secrets", "refuse:sdkNotReady"])
        XCTAssertNil(start.startTask)
        XCTAssertTrue(host.phase.canStart)
    }

    func testRecordModeGoesToItsOwnFlow() async {
        let (host, start) = make { $0.startMode = .record }
        await started(host, start)
        XCTAssertEqual(host.calls, ["recordFlow"])
    }

    func testASecondStartWhileOneRunsIsIgnored() async {
        let (host, start) = make { $0.holdMeeting = true }
        start.begin()
        await Task.yield()
        let before = host.calls
        start.begin()
        XCTAssertEqual(host.calls, before)
        host.holdMeeting = false
        host.release()
        await start.startTask?.value
    }

    // MARK: A step fails

    private func assertUnwound(_ host: FakeMeetingHost, message: String = "boom", file: StaticString = #filePath, line: UInt = #line) {
        let tail = host.calls.drop { !$0.hasPrefix("log:Failed:") }
        XCTAssertEqual(Array(tail.prefix(5)), [
            "log:Failed: \(message)", "failReadiness:\(message):fix", "notify", "windowFailed", "clearBar:home=false",
        ], file: file, line: line)
    }

    func testThePictureFailingUnwindsAndNeverReachesTheMeeting() async {
        let (host, start) = make { $0.failAt = "picture" }
        await started(host, start)
        await start.stopTask?.value
        assertUnwound(host)
        XCTAssertFalse(host.calls.contains("host:123"))
        XCTAssertFalse(host.calls.contains("live"))
        XCTAssertTrue(host.calls.contains("reset:keepJoin=true"))
        XCTAssertFalse(host.calls.contains("clearIsland"), "the island keeps the failure")
        XCTAssertTrue(host.calls.contains("letGo:window=true"))
        XCTAssertFalse(host.phase.isStopping)
    }

    func testTheMeetingFailingUnwindsAfterThePictureCameUp() async {
        let (host, start) = make { $0.failAt = "meeting" }
        await started(host, start)
        await start.stopTask?.value
        assertUnwound(host)
        XCTAssertTrue(host.calls.contains("pictureUp"))
        XCTAssertFalse(host.calls.contains("mark:meeting:done"))
        XCTAssertFalse(host.calls.contains("cues"))
    }

    func testAJoinFailingUnwindsToo() async {
        let (host, start) = make { $0.startMode = .join; $0.guestJoinPresent = true; $0.failAt = "meeting" }
        await started(host, start)
        await start.stopTask?.value
        assertUnwound(host)
    }

    func testAMeetingZoomEndedWhileStartingIsTheStartsFailure() async {
        let (host, start) = make { $0.isInMeeting = false }
        await started(host, start)
        await start.stopTask?.value
        assertUnwound(host, message: StartChoreography.meetingEndedWhileStarting)
        XCTAssertFalse(host.calls.contains("live"))
    }

    // MARK: Cancel and quit while starting

    func testCancelMidStartAbandonsWithoutAFailureCard() async {
        let (host, start) = make { $0.holdMeeting = true }
        start.begin()
        while !host.calls.contains("host:123") { await Task.yield() }
        start.stop()
        host.release()
        await start.startTask?.value
        await start.stopTask?.value
        XCTAssertTrue(host.calls.contains("log:Start cancelled."))
        XCTAssertFalse(host.calls.contains("notify"))
        XCTAssertFalse(host.calls.contains(where: { $0.hasPrefix("failReadiness") }))
        XCTAssertFalse(host.calls.contains("live"))
        XCTAssertTrue(host.calls.contains("clearIsland"), "a cancelled start folds its island")
        XCTAssertTrue(host.calls.contains("reset:keepJoin=false"))
        XCTAssertTrue(host.phase.canStart, "the next Start is possible once the start task and teardown finished")
    }

    func testStopOrderWhileStarting() async {
        let (host, start) = make { $0.holdMeeting = true }
        start.begin()
        while !host.calls.contains("host:123") { await Task.yield() }
        host.calls = []
        start.stop()
        host.release()
        await start.startTask?.value
        await start.stopTask?.value
        let stopCalls = host.calls.filter { !$0.hasPrefix("log:Start") && !$0.hasPrefix("mark:") && !$0.hasPrefix("finishReadiness") }
        XCTAssertEqual(stopCalls, [
            "clearBar:home=true", "disarmExit", "forgetFolder", "cancelCountdown", "releaseSurface", "abandonCallbacks",
            "stopCues", "log:Stopping\u{2026}", "closeChrome:fade=true", "closeApps", "stopFollow", "clearIsland",
            "letGo:window=true", "pause", "leave", "finishTape", "tearDownStage",
            "log:Session ended \u{2014} the camera and screen capture are off.", "reset:keepJoin=false",
            "resumePreview", "showMain", "present",
        ])
    }

    func testStopRoutesARecordSessionToItsOwnStop() async {
        let (host, start) = make()
        host.phase.apply(.recordStartRequested)
        start.stop()
        XCTAssertEqual(host.calls, ["stopRecordSession"])
    }

    func testStopWhileAlreadyStoppingIsIgnored() async {
        let (host, start) = make()
        await started(host, start)
        start.stop()
        let count = host.calls.count
        start.stop()
        XCTAssertEqual(host.calls.count, count)
        await start.stopTask?.value
    }

    func testALiveMeetingStopsWithoutRestoringHome() async {
        let (host, start) = make { $0.startInBar = false }
        await started(host, start)
        start.stop()
        await start.stopTask?.value
        XCTAssertTrue(host.calls.contains("clearBar:home=false"))
        XCTAssertTrue(host.calls.contains("closeChrome:fade=false"))
    }

    // MARK: The host goes away

    func testAHostThatIsGoneMakesEveryEntryANoOp() async {
        var host: FakeMeetingHost? = FakeMeetingHost()
        let start = MeetingStart(host: host!)
        host = nil
        start.begin()
        start.stop()
        XCTAssertNil(start.startTask)
        XCTAssertNil(start.stopTask)
    }
}
