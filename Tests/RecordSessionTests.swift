import XCTest

// Spec: studio-recording R65.1; session-phase follow-up
// Record mode's life through RecordSession's interface, with a fake host and the real RecordStartFlow and SessionPhase:
// start -> live -> take -> end, start refused, cancelled and failed starts, and stopping while a start is in flight.

private struct Boom: LocalizedError { var errorDescription: String? { "boom" } }

@MainActor
private final class FakeRecordHost: RecordSessionHost {
    var phase = SessionPhase()
    var calls: [String] = []
    var lines: [String] = []
    var countdownSeconds = 3
    var settledCount = 0
    func startSettled() { settledCount += 1 }
    var probe: Date?
    var countdownFinishes = true
    var gate = RecordSoundGate.proceed
    var buildError: Error?
    var rollError: Error?
    /// When set, buildPicture waits for `releaseBuild()`.
    var holdBuild = false
    private var buildWaiter: CheckedContinuation<Void, Never>?
    var building = false
    /// Stage (S14): a start that stops once the picture is up. Its two hooks are kept apart from `calls` so Record's
    /// exact call order stays what it always was.
    var startsWithTake = true
    var stageCalls: [String] = []
    func sessionIsUp() { stageCalls.append("sessionIsUp") }
    func sessionEnded() { stageCalls.append("sessionEnded") }

    func apply(_ event: SessionPhase.Event) { phase.apply(event) }
    func log(_ line: String) { lines.append(line) }

    func beginGetReady() { calls.append("beginGetReady") }
    func letTheIslandOpen() async { calls.append("island") }
    func markRecordStep(_ step: RecordStep, _ progress: RecordProgress) { calls.append("mark:\(step):\(progress)") }
    func buildPicture() async throws {
        calls.append("build")
        if holdBuild {
            building = true
            await withCheckedContinuation { buildWaiter = $0 }
            building = false
        }
        if let buildError { throw buildError }
    }
    func releaseBuild() { buildWaiter?.resume(); buildWaiter = nil }
    func pictureIsUp() { calls.append("pictureIsUp") }
    func askForMicrophone() async { calls.append("askMic") }
    func startSoundProbe() -> Date? { calls.append("probe"); return probe }
    func countdown(announceGo: Bool) async -> Bool { calls.append("countdown:go=\(announceGo)"); return countdownFinishes }
    func countdownGo() { calls.append("go") }
    func checkSound(since probeStart: Date) async -> RecordSoundGate { calls.append("checkSound"); return gate }

    func setTakeBusy(_ busy: Bool) { calls.append("busy:\(busy)") }
    func prepareTakeFolder() -> URL { calls.append("folder"); return URL(fileURLWithPath: "/tmp/take") }
    func rollTake() throws {
        calls.append("roll")
        if let rollError { throw rollError }
        phase.apply(.takeBegan)
    }
    func takeIsRolling(in folder: URL) { calls.append("rolling") }
    func discardTakeFolder() { calls.append("discard") }
    func micProbeOff() { calls.append("micProbeOff") }
    func finishTake(endsSession: Bool) async -> String? {
        calls.append("finishTake")
        guard phase.isRecording else { return nil }
        phase.apply(.takeFinishing); phase.apply(.takeSaved)
        return "/tmp/take/Recording.mp4"
    }

    /// A take still closing its file when End session lands (the console's Stop recording a moment before): it closes now.
    func waitForTakeFileToClose() async {
        guard phase.isSavingRecording else { return }
        calls.append("waitForTakeFile")
        phase.apply(.takeSaved)
    }

    func finishReadiness(liveConfirmed: Bool) { calls.append("finishReadiness:\(liveConfirmed)") }
    func failReadiness(_ message: String) { calls.append("failReadiness:\(message)") }
    func notifyStartFailed(_ message: String) { calls.append("notifyFailed") }
    func mainWindowStartFailed() { calls.append("windowFailed") }
    func flowAbandoned() { calls.append("abandoned") }
    func tearDownRecordingScene() async { calls.append("tearDown") }
    func revivePreview() { calls.append("revive") }
    func disarmExit() { calls.append("disarmExit") }
    func cancelCountdown() { calls.append("cancelCountdown") }
    func recordingFinished(path: String) { calls.append("finished:\(path)") }
    func reconcileWindow() { calls.append("reconcile") }
}

@MainActor
final class RecordSessionTests: XCTestCase {

    private func make() -> (RecordSession, FakeRecordHost) {
        let host = FakeRecordHost()
        return (RecordSession(host: host), host)
    }

    /// Lets the main actor run until `condition` holds (the flows are async but never sleep).
    private func settle(_ what: String = "", until condition: @autoclosure () -> Bool) async {
        for _ in 0..<2000 where !condition() { await Task.yield() }
        XCTAssertTrue(condition(), "never settled: \(what)")
    }

    func testStartToLiveToTakeToEnd() async {
        let (s, h) = make()
        s.getReady()
        await s.startTask?.value
        XCTAssertEqual(h.calls, [
            "beginGetReady", "island", "mark:picture:active", "build", "pictureIsUp", "mark:picture:done",
            "askMic", "probe", "countdown:go=false", "go",
            "mark:recording:active", "busy:true", "folder", "roll", "rolling", "busy:false", "micProbeOff",
            "mark:recording:done", "finishReadiness:true",
        ])
        XCTAssertTrue(h.phase.recordOnlyActive)
        XCTAssertTrue(h.phase.isRecording)

        h.calls = []
        s.stopSession()
        await settle("stop", until: h.calls.contains("finished:/tmp/take/Recording.mp4"))
        XCTAssertEqual(Array(h.calls.prefix(2)), ["disarmExit", "cancelCountdown"])
        XCTAssertEqual(Array(h.calls.dropFirst(2)), ["finishTake", "tearDown", "revive", "reconcile",
                                                    "finished:/tmp/take/Recording.mp4"])
        XCTAssertFalse(h.phase.isRecording)
        XCTAssertFalse(h.phase.recordOnlyActive)
        XCTAssertFalse(h.phase.isStopping)
        XCTAssertTrue(h.lines.contains("Stopping\u{2026}"))
    }

    func testCountdownOffSkipsTheGoBeat() async {
        let (s, h) = make()
        h.countdownSeconds = 0
        s.getReady()
        await s.startTask?.value
        XCTAssertFalse(h.calls.contains("go"))
        XCTAssertTrue(h.phase.isRecording)
    }

    func testStartRefusedWhileAnotherSessionIsUp() async {
        let (s, h) = make()
        h.phase.apply(.meetingStartRequested)
        s.getReady()
        XCTAssertNil(s.startTask)
        XCTAssertTrue(h.calls.isEmpty)
    }

    func testCancelledCountdownPutsEverythingAwayWithoutAnError() async {
        let (s, h) = make()
        h.countdownFinishes = false
        s.getReady()
        await s.startTask?.value
        XCTAssertEqual(h.lines, ["Recording cancelled."])
        XCTAssertFalse(h.calls.contains("roll"))
        XCTAssertFalse(h.calls.contains("failReadiness:boom"))
        XCTAssertEqual(Array(h.calls.suffix(6)), ["abandoned", "micProbeOff", "discard", "tearDown", "revive",
                                                  "finishReadiness:false"])
        XCTAssertTrue(h.calls.contains("tearDown"))
        XCTAssertEqual(h.calls.last, "finishReadiness:false")
        XCTAssertFalse(h.phase.recordOnlyActive)
        XCTAssertFalse(h.phase.isRunning)
    }

    func testAFailedPictureShowsTheFailureAndUnwinds() async {
        let (s, h) = make()
        h.buildError = Boom()
        s.getReady()
        await s.startTask?.value
        XCTAssertEqual(h.lines, ["Couldn\u{2019}t start recording: boom"])
        XCTAssertEqual(Array(h.calls.suffix(8)), ["abandoned", "micProbeOff", "discard", "tearDown", "revive",
                                                  "failReadiness:boom", "notifyFailed", "windowFailed"])
        XCTAssertFalse(h.calls.contains("askMic"))
        XCTAssertFalse(h.phase.isRunning)
    }

    func testARecorderThatWillNotStartDiscardsTheFolderAndFails() async {
        let (s, h) = make()
        h.rollError = Boom()
        s.getReady()
        await s.startTask?.value
        XCTAssertEqual(h.calls.filter { $0 == "discard" }.count, 2)   // the take's own, then the unwind's
        XCTAssertFalse(h.calls.contains("rolling"))
        XCTAssertTrue(h.calls.contains("failReadiness:boom"))
        XCTAssertEqual(h.calls.filter { $0 == "busy:false" }.count, 1)
        XCTAssertFalse(h.phase.isRecording)
    }

    func testNoSoundAndFixPutsTheStartAwayQuietly() async {
        let (s, h) = make()
        h.probe = Date()
        h.gate = .stopped
        s.getReady()
        await s.startTask?.value
        XCTAssertTrue(h.calls.contains("checkSound"))
        XCTAssertFalse(h.calls.contains("go"))
        XCTAssertFalse(h.calls.contains("roll"))
        XCTAssertEqual(h.lines, ["Recording cancelled."])
    }

    func testSoundCheckCancelledReadsAsACancelledStart() async {
        let (s, h) = make()
        h.probe = Date()
        h.gate = .cancelled
        s.getReady()
        await s.startTask?.value
        XCTAssertEqual(h.lines, ["Recording start cancelled."])
        XCTAssertFalse(h.calls.contains("roll"))
    }

    func testSoundThatIsFineCarriesOn() async {
        let (s, h) = make()
        h.probe = Date()
        h.gate = .proceed
        s.getReady()
        await s.startTask?.value
        XCTAssertTrue(h.phase.isRecording)
    }

    func testStopWhileStartingWaitsForTheStartAndNoTakeBegins() async {
        let (s, h) = make()
        h.holdBuild = true
        s.getReady()
        await settle("build running", until: h.building)
        s.stopSession()
        // The stop does not finish while the start's step is still running.
        for _ in 0..<50 { await Task.yield() }
        XCTAssertFalse(h.calls.contains("finishTake"))
        h.releaseBuild()
        await settle("stop done", until: h.calls.contains("reconcile"))
        XCTAssertFalse(h.calls.contains("roll"))
        XCTAssertFalse(h.calls.contains("askMic"))
        XCTAssertTrue(h.lines.contains("Recording start cancelled."))
        // The unwind of the start runs before the stop's own finish.
        let tearDowns = h.calls.indices.filter { h.calls[$0] == "tearDown" }
        let finish = h.calls.firstIndex(of: "finishTake")!
        XCTAssertTrue(tearDowns.first! < finish)
        XCTAssertFalse(h.phase.isStopping)
        XCTAssertFalse(h.phase.isRunning)
    }

    func testASecondStopWhileStoppingIsIgnored() async {
        let (s, h) = make()
        s.getReady()
        await s.startTask?.value
        s.stopSession()
        s.stopSession()
        await settle("stop done", until: h.calls.contains("reconcile"))
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(h.calls.filter { $0 == "finishTake" }.count, 1)
    }

    // Spec: session-phase follow-up (weak hosts)
    func testAHostThatIsGoneMakesEveryEntryANoOp() async {
        var host: FakeRecordHost? = FakeRecordHost()
        let session = RecordSession(host: host!)
        host = nil
        session.getReady()
        session.stopSession()
        XCTAssertNil(session.startTask)
    }

    // MARK: Stage (S14): a session with no take, and takes inside it

    private func stageSession() async -> (RecordSession, FakeRecordHost) {
        let (s, h) = make()
        h.startsWithTake = false
        s.getReady()
        await s.startTask?.value
        return (s, h)
    }

    func testStageStartBuildsThePictureAndStopsWithNoTake() async {
        let (_, h) = await stageSession()
        XCTAssertEqual(h.calls, ["beginGetReady", "island", "mark:picture:active", "build", "pictureIsUp",
                                 "mark:picture:done", "finishReadiness:false"])
        XCTAssertEqual(h.stageCalls, ["sessionIsUp"])
        XCTAssertTrue(h.phase.recordOnlyActive)
        XCTAssertFalse(h.phase.isRunning)
        // Start Session never counts down (S14.2): no microphone ask, no probe, no countdown, no tape.
        XCTAssertFalse(h.calls.contains { $0.hasPrefix("countdown") || $0 == "go" || $0 == "roll" })
        // The console waits for the settled start, which is announced once the start task has ended.
        XCTAssertEqual(h.settledCount, 1)
        XCTAssertFalse(h.phase.isRunning)
        XCTAssertFalse(h.phase.isRecording)
    }

    func testRecordStartDoesNotAnnounceASessionWithoutATake() async {
        let (s, h) = make()
        s.getReady()
        await s.startTask?.value
        XCTAssertEqual(h.stageCalls, [], "Record's start takes, so there is nothing to open")
        XCTAssertTrue(h.phase.isRecording)
    }

    func testAFailedStagePictureStillUnwinds() async {
        let (s, h) = make()
        h.startsWithTake = false
        h.buildError = Boom()
        s.getReady()
        await s.startTask?.value
        XCTAssertTrue(h.calls.contains("failReadiness:boom"))
        XCTAssertEqual(h.stageCalls, [])
        XCTAssertFalse(h.phase.recordOnlyActive)
    }

    func testStartTakeRunsTheRecordStepsAndKeepsTheSession() async {
        let (s, h) = await stageSession()
        h.calls = []
        s.startTake()
        await settle("take", until: h.phase.isRecording)
        await s.takeTask?.value
        XCTAssertEqual(h.calls, ["askMic", "probe", "countdown:go=false", "go",
                                 "busy:true", "folder", "roll", "rolling", "busy:false", "micProbeOff"])
        XCTAssertTrue(h.phase.recordOnlyActive)
    }

    func testStartTakeIsRefusedWithNoSessionOrWhileOneRolls() async {
        let (s, h) = make()
        s.startTake()
        XCTAssertNil(s.takeTask)
        XCTAssertTrue(h.calls.isEmpty)

        let (s2, h2) = await stageSession()
        s2.startTake()
        await s2.takeTask?.value
        h2.calls = []
        s2.startTake()
        XCTAssertNil(s2.takeTask, "a second Record while one rolls does nothing")
        XCTAssertTrue(h2.calls.isEmpty)
    }

    func testACancelledCountdownLeavesTheSessionUpWithNoTake() async {
        let (s, h) = await stageSession()
        h.countdownFinishes = false
        h.calls = []
        s.startTake()
        await s.takeTask?.value
        XCTAssertEqual(h.lines.last, "Recording cancelled.")
        XCTAssertFalse(h.calls.contains("roll"))
        XCTAssertFalse(h.calls.contains("tearDown"))
        XCTAssertTrue(h.phase.recordOnlyActive)
        XCTAssertFalse(h.phase.isRecording)
    }

    func testATakeThatCannotStartKeepsTheSession() async {
        let (s, h) = await stageSession()
        h.rollError = Boom()
        h.calls = []
        s.startTake()
        await s.takeTask?.value
        XCTAssertTrue(h.calls.contains("notifyFailed"))
        XCTAssertFalse(h.calls.contains("tearDown"))
        XCTAssertTrue(h.phase.recordOnlyActive)
        XCTAssertFalse(h.phase.isRecording)
    }

    func testEndTakeSavesTheTakeKeepsTheSessionAndAsksAfterwards() async {
        let (s, h) = await stageSession()
        s.startTake()
        await s.takeTask?.value
        h.calls = []
        s.endTake()
        await settle("end take", until: h.calls.contains("finished:/tmp/take/Recording.mp4"))
        XCTAssertEqual(h.calls, ["disarmExit", "finishTake", "reconcile", "finished:/tmp/take/Recording.mp4"])
        XCTAssertTrue(h.phase.recordOnlyActive, "the picture and session stay up")
        XCTAssertFalse(h.phase.isRecording)
        XCTAssertEqual(h.stageCalls, ["sessionIsUp"], "ending a take does not end the session")

        // A second take in the same session.
        h.calls = []
        s.startTake()
        await s.takeTask?.value
        XCTAssertTrue(h.phase.isRecording)
    }

    func testEndTakeWithNothingRollingDoesNothing() async {
        let (s, h) = await stageSession()
        h.calls = []
        s.endTake()
        XCTAssertTrue(h.calls.isEmpty)
    }

    func testEndSessionSavesARollingTakeThenClosesTheSession() async {
        let (s, h) = await stageSession()
        s.startTake()
        await s.takeTask?.value
        h.calls = []
        s.stopSession()
        await settle("end session", until: h.calls.contains("finished:/tmp/take/Recording.mp4"))
        XCTAssertEqual(Array(h.calls.dropFirst(2)), ["finishTake", "tearDown", "revive", "reconcile",
                                                    "finished:/tmp/take/Recording.mp4"])
        XCTAssertEqual(h.stageCalls, ["sessionIsUp", "sessionEnded"])
        XCTAssertFalse(h.phase.recordOnlyActive)
    }

    // Spec: studio-recording R126.1. A file already closing is waited for before anything is put away.
    func testEndSessionWhileTheFileIsStillClosingWaitsForItBeforeTearingDown() async {
        let (s, h) = await stageSession()
        s.startTake()
        await s.takeTask?.value
        h.phase.apply(.takeFinishing)   // Stop recording was pressed a moment ago; the writer is still finishing
        XCTAssertTrue(h.phase.isSavingRecording)
        h.calls = []
        s.stopSession()
        await settle("end session", until: h.stageCalls.contains("sessionEnded"))
        let wait = h.calls.firstIndex(of: "waitForTakeFile"), tear = h.calls.firstIndex(of: "tearDown")
        XCTAssertNotNil(wait)
        XCTAssertNotNil(tear)
        XCTAssertLessThan(wait ?? 99, tear ?? 0, "the picture and capture sources go only after the file is closed")
        XCTAssertFalse(h.phase.isSavingRecording)
    }

    func testEndSessionWithNoTakeClosesTheSession() async {
        let (s, h) = await stageSession()
        s.stopSession()
        await settle("end session", until: h.stageCalls.contains("sessionEnded"))
        XCTAssertFalse(h.phase.recordOnlyActive)
        XCTAssertFalse(h.calls.contains(where: { $0.hasPrefix("finished:") }), "no take, no after-recording question")
    }
}
