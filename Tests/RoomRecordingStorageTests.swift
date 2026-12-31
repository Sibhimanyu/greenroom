import XCTest

// plans/rooms/briefs/step14-recordings.md, "How it is stored": in a room every Record to Stop has a folder of its
// own. Made-up folders only; fake recorder and host at SessionRun's two seams.

private final class Recorder: TakeRecorder {
    var isPaused = false
    var recordingURL: URL?
    var elapsedMilliseconds: Int?
    var pausedSeconds: TimeInterval = 0
    var refuses = false
    var holdsTheClose = false
    private var count = 0

    func configure(_ settings: TakeSettings) {}
    func start(in folder: URL) throws {
        if refuses { throw RecorderError.writerRejected("test") }
        count += 1
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Greenroom \(count).mp4")
        FileManager.default.createFile(atPath: url.path, contents: Data("take \(count)".utf8))
        TakeMarkerStore.write(TakeMarker(file: url.lastPathComponent, startedAt: Date(), pid: 1), in: folder)
        recordingURL = url
    }
    func pause() -> Bool { isPaused = true; return true }
    func resume() -> Bool { isPaused = false; return true }
    func stop() async -> URL? {
        while holdsTheClose { try? await Task.sleep(nanoseconds: 2_000_000) }
        if let url = recordingURL { TakeMarkerStore.remove(in: url.deletingLastPathComponent()) }
        return recordingURL
    }
}

/// The coordinator's part in a room (`CoordinatorController+RoomRecording`), over the same folder rules.
@MainActor
private final class RoomHost: SessionRunHost {
    var phase = SessionPhase()
    var sessionFolder: URL?
    var closed: [URL] = []
    let root: URL
    init(root: URL) { self.root = root }

    func apply(_ event: SessionPhase.Event) { phase.apply(event) }
    func log(_ line: String) {}
    func notify(title: String, body: String) {}
    func announceTakeStarted() {}
    func checkFreeSpace() {}
    func prepareTake() -> TakeSettings { TakeSettings() }
    func takeIsRolling(wantsMeetingAudio: Bool) {}
    func stopMeetingAudio() {}
    func stopLayerEvents() {}
    func refreshSoundRoutes() {}
    func noteLayerPause(_ paused: Bool) {}
    func adoptPendingClips(recordedAt path: String) -> Int { 0 }
    func recordingFinished(path: String) {}
    func savedBody(_ base: String) -> String { base }

    func readyTakeFolder() {
        sessionFolder = RoomRecordingFolder.next(held: sessionFolder, name: "Hall", now: Date(timeIntervalSince1970: 0), in: root)
    }
    func takeDidNotStart() {
        if let folder = sessionFolder, !RoomRecordingFolder.holdsRecording(folder) { sessionFolder = nil }
    }
    func takeClosed(in folder: URL) {
        closed.append(folder)
        if sessionFolder == folder { sessionFolder = nil }
    }
}

@MainActor
final class RoomRecordingStorageTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUp() {
        root = fm.temporaryDirectory.appendingPathComponent("room-recordings-\(UUID().uuidString)")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: root) }

    private func make() -> (SessionRun, RoomHost, Recorder) {
        let host = RoomHost(root: root)
        host.phase.apply(.recordStartRequested); host.phase.apply(.recordPictureUp)
        host.phase.apply(.recordStartTaskFinished(startID: host.phase.startID))
        let run = SessionRun(host: host), recorder = Recorder()
        run.attach(recorder)
        return (run, host, recorder)
    }

    private func folders() -> [String] { ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted() }
    private func takes(_ folder: URL) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".mp4") }.sorted()
    }

    func testTwoRecordingsInOneOpeningHaveTheirOwnFolders() async throws {
        let (run, host, _) = make()
        try run.beginTake()
        let first = await run.stopTake(.recordTake)
        try run.beginTake()
        let second = await run.stopTake(.recordTake)
        XCTAssertEqual(host.closed.count, 2)
        XCTAssertNotEqual(host.closed[0], host.closed[1])
        XCTAssertEqual(takes(host.closed[0]), [URL(fileURLWithPath: first!).lastPathComponent])
        XCTAssertEqual(takes(host.closed[1]), [URL(fileURLWithPath: second!).lastPathComponent])
        XCTAssertEqual(try String(contentsOfFile: first!, encoding: .utf8), "take 1", "the first is untouched")
        XCTAssertNil(host.sessionFolder, "between two recordings the room holds no folder")
    }

    func testPauseStaysInsideOneRecording() async throws {
        let (run, host, _) = make()
        try run.beginTake()
        run.togglePause()
        run.togglePause()
        _ = await run.stopTake(.recordTake)
        XCTAssertEqual(folders().count, 1)
        XCTAssertEqual(takes(host.closed[0]).count, 1)
    }

    func testRecordWhileSavingIsRefusedAndMixesNothing() async throws {
        let (run, host, recorder) = make()
        try run.beginTake()
        let first = host.sessionFolder
        recorder.holdsTheClose = true
        let stopping = Task { await run.stopTake(.recordTake) }
        while !host.phase.isSavingRecording { await Task.yield() }
        XCTAssertThrowsError(try run.beginTake())
        XCTAssertEqual(host.sessionFolder, first, "the saving recording keeps its folder")
        XCTAssertEqual(folders().count, 1)
        recorder.holdsTheClose = false
        _ = await stopping.value
        try run.beginTake()
        XCTAssertNotEqual(host.sessionFolder, first)
        XCTAssertEqual(takes(first!).count, 1)
        _ = await run.stopTake(.recordTake)
    }

    func testARecordingThatEndsWithTheCallClosesItsOwnFolder() async throws {
        let (run, host, _) = make()
        try run.beginTake()
        let folder = host.sessionFolder!
        _ = await run.finishAtMeetingEnd()?.value
        XCTAssertEqual(host.closed, [folder])
    }

    func testAStartThatFailsLeavesNothingHeld() {
        let (run, host, recorder) = make()
        recorder.refuses = true
        XCTAssertThrowsError(try run.beginTake())
        XCTAssertNil(host.sessionFolder)
        XCTAssertTrue(host.closed.isEmpty)
    }

    func testAFolderWithNothingRecordedIsEmptyWhateverItsName() throws {
        let folder = root.appendingPathComponent("Hall")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var meta = SessionMetadata()
        meta.title = "Hall"
        meta.save(in: folder)
        XCTAssertFalse(SessionFolderRules.isEffectivelyEmpty(folder), "the everyday app keeps a named folder")
        XCTAssertTrue(SessionFolderRules.holdsNothingRecorded(folder))
        try Data("x".utf8).write(to: folder.appendingPathComponent("Greenroom.mp4"))
        XCTAssertFalse(SessionFolderRules.holdsNothingRecorded(folder))
    }

    // MARK: A crash in the second

    func testACrashInTheSecondLeavesTheFirstAlone() async throws {
        let (run, host, _) = make()
        try run.beginTake()
        _ = await run.stopTake(.recordTake)
        try run.beginTake()   // never stopped
        let first = host.closed[0], second = host.sessionFolder!
        XCTAssertNil(TakeMarkerStore.read(in: first))
        XCTAssertEqual(TakeMarkerStore.read(in: second)?.file, takes(second).first)
        var facts = RecoveryFacts()
        XCTAssertTrue(TakeRecoveryPlan.steps(facts).isEmpty, "nothing to do for the first")
        facts.hasMarker = true
        XCTAssertFalse(TakeRecoveryPlan.steps(facts).isEmpty)
    }
}
