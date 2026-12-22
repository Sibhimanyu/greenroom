import XCTest

// Spec: studio-recording R65.1; crash-safe-recording R2
// The take lifecycle through SessionRun's interface, with a fake recorder and a fake host at the two seams. No
// screen, camera, window or app is involved.

/// Mimics the real recorder's contract: the marker is written before media at start, and removed once the take is
/// closed, whichever way it ends (a normal stop, a stop that saved nothing, the recorder ending itself).
private final class FakeRecorder: TakeRecorder {
    var isPaused = false
    var recordingURL: URL?
    var elapsedMilliseconds: Int?
    var pausedSeconds: TimeInterval = 0
    var settings: TakeSettings?
    var rolling = false
    var framesArrive = true
    var calls: [String] = []
    var refusesToStart = false

    func configure(_ s: TakeSettings) { settings = s; calls.append("configure") }
    func start(in folder: URL) throws {
        calls.append("start")
        if refusesToStart { throw RecorderError.writerRejected("test") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Take \(calls.count).mp4")
        FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
        recordingURL = url
        TakeMarkerStore.write(TakeMarker(file: url.lastPathComponent, startedAt: Date(), pid: 1), in: folder)
        rolling = true
    }
    func pause() -> Bool { guard rolling, !isPaused else { return false }; isPaused = true; calls.append("pause"); return true }
    func resume() -> Bool { guard isPaused else { return false }; isPaused = false; calls.append("resume"); return true }
    /// A take that ended itself, its close held open until `finishClosing()`.
    var closingItself = false
    var holdsTheClose = false
    func finishClosing() { holdsTheClose = false }

    func stop() async -> URL? {
        calls.append("stop")
        if closingItself {
            while holdsTheClose { try? await Task.sleep(nanoseconds: 2_000_000) }
            return recordingURL
        }
        guard rolling, let url = recordingURL else { return nil }
        rolling = false; isPaused = false
        TakeMarkerStore.remove(in: url.deletingLastPathComponent())
        if !framesArrive { try? FileManager.default.removeItem(at: url); return nil }
        return url
    }
    /// The writer gave up (disk full): the owner is told at once, and `stop()` waits for the close.
    func endItself() {
        rolling = false; isPaused = false; closingItself = true
        TakeMarkerStore.remove(in: recordingURL!.deletingLastPathComponent())
    }
}

@MainActor
private final class FakeHost: SessionRunHost {
    var phase = SessionPhase()
    var sessionFolder: URL?
    var lines: [String] = []
    var notices: [String] = []
    var events: [SessionPhase.Event] = []
    var effects: [String] = []
    var meetingAudio = false
    var marks = 0
    var finishedPaths: [String] = []

    func apply(_ event: SessionPhase.Event) { events.append(event); phase.apply(event) }
    func log(_ line: String) { lines.append(line) }
    func notify(title: String, body: String) { notices.append(title) }
    func announceTakeStarted() { notices.append("Recording started") }
    func checkFreeSpace() { effects.append("space") }
    func prepareTake() -> TakeSettings {
        effects.append("prepare")
        var s = TakeSettings(); s.recordsMeetingAudio = meetingAudio; return s
    }
    func takeIsRolling(wantsMeetingAudio: Bool) { effects.append("rolling:\(wantsMeetingAudio)") }
    func stopMeetingAudio() { effects.append("audioOff") }
    func stopLayerEvents() { effects.append("layersOff") }
    func refreshSoundRoutes() { effects.append("routes") }
    func noteLayerPause(_ paused: Bool) { effects.append("layerPause:\(paused)") }
    func adoptPendingClips(recordedAt path: String) -> Int { effects.append("adopt"); return marks }
    func recordingFinished(path: String) { finishedPaths.append(path) }
    func savedBody(_ base: String) -> String { base }
}

@MainActor
final class SessionRunTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("session-run-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func make(inMeeting: Bool = true) -> (SessionRun, FakeHost, FakeRecorder) {
        let host = FakeHost()
        host.sessionFolder = folder
        // A live meeting: the session phase is what the coordinator would hold.
        if inMeeting {
            host.phase.apply(.meetingStartRequested); host.phase.apply(.meetingPictureUp)
            host.phase.apply(.meetingStartTaskFinished(startID: host.phase.startID))
        } else {
            host.phase.apply(.recordStartRequested); host.phase.apply(.recordPictureUp)
            host.phase.apply(.recordStartTaskFinished(startID: host.phase.startID))
        }
        let run = SessionRun(host: host)
        let rec = FakeRecorder()
        run.attach(rec)
        host.events = []
        return (run, host, rec)
    }

    private var markerExists: Bool { TakeMarkerStore.read(in: folder) != nil }

    func testStartPauseResumeStop() async throws {
        let (run, host, rec) = make()
        try run.beginTake()
        XCTAssertTrue(host.phase.isRecording)
        XCTAssertTrue(markerExists, "the marker is written before media (R2)")
        XCTAssertEqual(host.effects, ["space", "prepare", "rolling:false"])
        XCTAssertNotNil(run.takeStartedAt)

        run.togglePause()
        XCTAssertTrue(host.phase.isRecordingPaused)
        run.togglePause()
        XCTAssertFalse(host.phase.isRecordingPaused)
        XCTAssertEqual(host.events, [.takeBegan, .takePaused, .takeResumed])

        let path = await run.stopTake(.meetingButton)
        XCTAssertNotNil(path)
        XCTAssertEqual(host.events.suffix(2), [.takeFinishing, .takeSaved])
        XCTAssertFalse(host.phase.isRecording)
        XCTAssertFalse(markerExists, "the marker goes once the take is closed")
        XCTAssertEqual(host.finishedPaths, [path!])
        XCTAssertNil(run.takeStartedAt)
        XCTAssertEqual(rec.calls, ["configure", "start", "pause", "resume", "stop"])
    }

    func testStopOrderIsAudioLayersThenFile() async throws {
        let (run, host, _) = make()
        try run.beginTake()
        host.effects = []
        await run.stopTake(.meetingButton)
        XCTAssertEqual(host.effects, ["audioOff", "layersOff", "adopt"])
    }

    func testRecordTakeStyleDoesNotHandOffTheUpload() async throws {
        let (run, host, _) = make(inMeeting: false)
        try run.beginTake()
        let path = await run.stopTake(.recordTake)
        XCTAssertNotNil(path)
        XCTAssertTrue(host.finishedPaths.isEmpty, "Record mode hands off after the picture is put away")
    }

    func testStopWithoutAPictureSavesNothingAndClearsTheMarker() async throws {
        let (run, host, rec) = make()
        rec.framesArrive = false
        try run.beginTake()
        let path = await run.stopTake(.meetingButton)
        XCTAssertNil(path)
        XCTAssertEqual(host.lines.last, "Recording stopped.")
        XCTAssertFalse(markerExists)
        XCTAssertFalse(host.phase.isRecording)
    }

    func testStopWithNothingRollingDoesNothing() async {
        let (run, host, rec) = make()
        let path = await run.stopTake(.recordTake)
        XCTAssertNil(path)
        XCTAssertTrue(host.events.isEmpty)
        XCTAssertFalse(rec.calls.contains("stop"))
    }

    func testPauseWithNothingRollingDoesNothing() {
        let (run, host, rec) = make()
        run.togglePause()
        XCTAssertTrue(host.events.isEmpty)
        XCTAssertTrue(rec.calls.isEmpty)
    }

    func testBeginRefusedWhileTheLastFileIsSaving() throws {
        let (run, host, _) = make()
        host.phase.apply(.takeBegan); host.phase.apply(.takeFinishing)
        XCTAssertThrowsError(try run.beginTake()) { XCTAssertTrue("\($0)".contains("stillSaving")) }
    }

    func testBeginWithoutAFolderOrRecorderThrowsAndLogs() {
        let (run, host, _) = make()
        host.sessionFolder = nil
        XCTAssertThrowsError(try run.beginTake())
        XCTAssertTrue(host.lines.contains { $0.hasPrefix("Not recording: there is no session folder") })
        run.detach()
        host.sessionFolder = folder
        XCTAssertThrowsError(try run.beginTake())
        XCTAssertFalse(markerExists)
    }

    func testRecorderRefusingToStartLeavesNoTake() {
        let (run, host, rec) = make()
        rec.refusesToStart = true
        XCTAssertThrowsError(try run.beginTake())
        XCTAssertFalse(host.phase.isRecording)
        XCTAssertNil(run.takeStartedAt)
        XCTAssertFalse(markerExists)
    }

    func testMeetingAudioIsWantedOnlyWhenTheSettingsSay() throws {
        let (run, host, _) = make()
        host.meetingAudio = true
        try run.beginTake()
        XCTAssertEqual(host.effects.last, "rolling:true")
    }

    /// Lets the main actor run what is queued, until `done` (or a second has passed).
    private func settle(_ done: () -> Bool) async {
        for _ in 0..<200 {
            if done() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    /// A rolling take that ends itself, its close held open.
    private func endingItself(marks: Int = 0) async throws -> (SessionRun, FakeHost, FakeRecorder) {
        let (run, host, rec) = make()
        host.marks = marks
        try run.beginTake()
        rec.holdsTheClose = true
        rec.endItself()
        run.recorderEndedItself("Disk full")
        await settle { rec.calls.contains("stop") }
        return (run, host, rec)
    }

    func testRecorderEndingItselfIsSavingUntilTheFileIsClosed() async throws {
        let (run, host, rec) = try await endingItself(marks: 2)
        XCTAssertTrue(host.phase.isSavingRecording, "Record, quit and stillSaving wait")
        XCTAssertFalse(host.phase.isRecording)
        XCTAssertEqual(host.notices.filter { $0 == "Recording stopped" }.count, 1, "told at once")
        XCTAssertTrue(host.finishedPaths.isEmpty)
        run.recorderEndedItself("again")   // a late callback says nothing more
        XCTAssertEqual(host.notices.filter { $0 == "Recording stopped" }.count, 1)

        rec.finishClosing()
        await settle { !host.phase.isSavingRecording }
        XCTAssertFalse(host.phase.isSavingRecording)
        XCTAssertFalse(markerExists)
        XCTAssertEqual(host.finishedPaths.count, 1)
        XCTAssertEqual(host.effects.filter { $0 == "adopt" }.count, 1)
        XCTAssertTrue(host.lines.last?.hasPrefix("Recording kept:") == true)
        XCTAssertTrue(host.lines.last?.hasSuffix("(2 clips marked)") == true)
        XCTAssertFalse(host.notices.contains("Recording saved"))
    }

    func testStartDuringTheCloseIsRefused() async throws {
        let (run, host, rec) = try await endingItself()
        XCTAssertThrowsError(try run.beginTake()) { XCTAssertTrue("\($0)".contains("stillSaving")) }
        rec.finishClosing()
        await settle { !host.phase.isSavingRecording }
    }

    func testStopDuringTheCloseAddsNothing() async throws {
        let (run, host, rec) = try await endingItself()
        let path = await run.stopTake(.meetingButton)
        XCTAssertNil(path)
        rec.finishClosing()
        await settle { !host.phase.isSavingRecording }
        XCTAssertEqual(host.finishedPaths.count, 1)
        XCTAssertEqual(host.effects.filter { $0 == "adopt" }.count, 1)
        XCTAssertEqual(rec.calls.filter { $0 == "stop" }.count, 1)
    }

    func testEndSessionDuringTheCloseTakesItOver() async throws {
        let (run, host, rec) = try await endingItself()
        let task = try XCTUnwrap(run.finishAtMeetingEnd())
        rec.finishClosing()
        let saved = await task.value
        XCTAssertNotNil(saved)
        XCTAssertTrue(host.finishedPaths.isEmpty, "End Session hands the file off itself, once")
        XCTAssertEqual(host.effects.filter { $0 == "adopt" }.count, 1)
        XCTAssertEqual(host.events.filter { $0 == .takeSaved }.count, 1)
    }

    func testQuitDuringTheCloseWaitsForTheFile() async throws {
        let (run, host, rec) = try await endingItself()
        defer { withExtendedLifetime(run) {} }
        XCTAssertEqual(LiveExit.quitTakeStep(isRecording: host.phase.isRecording, fileClosing: host.phase.isSavingRecording),
                       .waitForFile)
        rec.finishClosing()
        await settle { !host.phase.isSavingRecording }
        XCTAssertEqual(LiveExit.quitTakeStep(isRecording: host.phase.isRecording, fileClosing: host.phase.isSavingRecording),
                       .nothing)
    }

    func testRecorderEndingItselfWhilePausedLeavesNothingRolling() async throws {
        let (run, host, rec) = make()
        try run.beginTake()
        run.togglePause()
        rec.endItself()
        run.recorderEndedItself("Disk full")
        XCTAssertFalse(host.phase.isRecording)
        await settle { !host.phase.isSavingRecording }
        XCTAssertFalse(host.phase.isSavingRecording)
    }

    func testRecordModeTakeAfterTake() async throws {
        let (run, host, rec) = make(inMeeting: false)
        var paths: [String] = []
        for _ in 0..<3 {
            try run.beginTake()
            XCTAssertTrue(host.phase.isRecording)
            XCTAssertTrue(markerExists)
            let saved = await run.stopTake(.recordTake)
            paths.append(try XCTUnwrap(saved))
            XCTAssertFalse(host.phase.isRecording)
            XCTAssertFalse(markerExists)
        }
        XCTAssertEqual(Set(paths).count, 3, "each take is its own file")
        XCTAssertEqual(rec.calls.filter { $0 == "start" }.count, 3)
    }

    func testEndSessionClosesTheFileInTheBackground() async throws {
        let (run, host, _) = make()
        try run.beginTake()
        let task = try XCTUnwrap(run.finishAtMeetingEnd())
        XCTAssertTrue(host.phase.isSavingRecording, "saving from the moment End is pressed")
        let saved = await task.value
        XCTAssertNotNil(saved)
        XCTAssertFalse(host.phase.isSavingRecording)
        XCTAssertFalse(markerExists)
        XCTAssertEqual(host.events.suffix(2), [.takeFinishingAtMeetingEnd, .takeSaved])
    }

    func testEndSessionWithNothingRollingHasNothingToWaitFor() {
        let (run, _, _) = make()
        XCTAssertNil(run.finishAtMeetingEnd())
    }

    func testStopWhileStartingNeverBeganATake() async {
        // Stop pressed while the start task still runs: no take exists, so ending one is a no-op and no marker appears.
        let host = FakeHost()
        host.sessionFolder = folder
        host.phase.apply(.meetingStartRequested)
        let run = SessionRun(host: host)
        let rec = FakeRecorder()
        run.attach(rec)
        host.apply(.stopRequested)
        let path = await run.stopTake(.meetingButton)
        XCTAssertNil(path)
        XCTAssertNil(run.finishAtMeetingEnd())
        XCTAssertFalse(markerExists)
        XCTAssertFalse(rec.calls.contains("stop"))
    }

    func testElapsedUsesTheFilesClockOnceItsFirstFrameIsWritten() throws {
        let (run, host, rec) = make()
        XCTAssertNil(run.elapsed())
        try run.beginTake()
        let start = try XCTUnwrap(run.takeStartedAt)
        rec.pausedSeconds = 2
        XCTAssertEqual(try XCTUnwrap(run.elapsed(at: start.addingTimeInterval(10))), 8, accuracy: 0.001)
        rec.elapsedMilliseconds = 4500
        XCTAssertEqual(try XCTUnwrap(run.elapsed(at: start.addingTimeInterval(10))), 4.5, accuracy: 0.001)
        _ = host
    }
}
