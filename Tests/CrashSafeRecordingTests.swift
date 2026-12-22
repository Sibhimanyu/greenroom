import XCTest

// Spec: crash-safe-recording. The pure rules only: the take marker, which takes
// need recovery, the layers' layout and the voices list rebuilt from what a
// crash left, and the sentences. The real writers are killed by
// scripts/crash-test.sh.

final class CrashSafeRecordingTests: XCTestCase {
    private func temp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("crash-safe-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // Spec: crash-safe-recording R1
    func testVoiceFilesAreFragmentedAtLeastAsOftenAsTheTake() {
        XCTAssertEqual(VoiceRules.fragmentSeconds, 1)
        XCTAssertLessThanOrEqual(VoiceRules.fragmentSeconds, StageEncoderRules.fragmentSeconds)
    }

    // Spec: crash-safe-recording R1. Worst case for a quiet voice: padded to 1 s behind the take, every
    // tick, then one fragment, must stay inside the 3 s the spec allows.
    func testAQuietVoiceCannotTrailTheTakeByMoreThanThreeSeconds() {
        let padLag = 1.0
        XCTAssertLessThanOrEqual(padLag + VoiceRules.padTickSeconds + VoiceRules.fragmentSeconds, 3)
    }

    // Spec: crash-safe-recording R2
    func testMarkerIsWrittenReadAndRemoved() {
        let folder = temp()
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(TakeMarkerStore.read(in: folder))
        let marker = TakeMarker(file: "2026-11-30 10-00-00.mp4", startedAt: Date(timeIntervalSince1970: 1_800_000_000), pid: 4242)
        XCTAssertTrue(TakeMarkerStore.write(marker, in: folder))
        XCTAssertEqual(TakeMarkerStore.read(in: folder), marker)
        TakeMarkerStore.remove(in: folder)
        XCTAssertNil(TakeMarkerStore.read(in: folder))
        XCTAssertEqual(TakeMarkerStore.fileName, "take-in-progress.json")
    }

    // Spec: crash-safe-recording R2
    func testAFolderHoldingOnlyTheMarkerCountsAsEmpty() {
        let folder = temp()
        defer { try? FileManager.default.removeItem(at: folder) }
        TakeMarkerStore.write(TakeMarker(file: "a.mp4", startedAt: Date(), pid: 1), in: folder)
        XCTAssertTrue(SessionFolderRules.isEffectivelyEmpty(folder))
        try? Data([1]).write(to: folder.appendingPathComponent("a.mp4"))
        XCTAssertFalse(SessionFolderRules.isEffectivelyEmpty(folder))
    }

    // Spec: crash-safe-recording R2
    func testAMarkerWhoseProcessRunsIsLeftAlone() {
        let began = Date(timeIntervalSince1970: 1_000_000)
        func owned(_ marker: Int32, running: Bool, processStart: Date?) -> Bool {
            CrashRecoveryRules.isOwnedByLiveProcess(markerPID: marker, selfPID: 99, startedAt: began,
                                                    isRunning: { _ in running }, processStart: { _ in processStart })
        }
        XCTAssertTrue(owned(10, running: true, processStart: began.addingTimeInterval(-60)))
        XCTAssertTrue(owned(10, running: true, processStart: began.addingTimeInterval(0.6)), "the marker's time is kept to the second")
        XCTAssertTrue(owned(10, running: true, processStart: nil))
        XCTAssertFalse(owned(10, running: true, processStart: began.addingTimeInterval(30)), "a reused number")
        XCTAssertFalse(owned(10, running: false, processStart: nil))
        XCTAssertFalse(owned(99, running: true, processStart: began))
    }

    // Spec: crash-safe-recording R3
    func testHeaderAndFirstLinesCarryTheNumbersTheFinalFileNeeds() {
        let header = LayerStore.headerEvent(canvas: LayerSize(width: 1920, height: 1080), frameRate: 30)
        XCTAssertEqual(header.type, "header")
        let first = LayerStore.firstFrameEvent(seconds: 12.5)
        XCTAssertEqual(first.type, "first")
        let parts = LayerRecovery.split([header, first, LayerEvent(t: 0, type: "snapshot")])
        XCTAssertEqual(parts.canvas, LayerSize(width: 1920, height: 1080))
        XCTAssertEqual(parts.frameRate, 30)
        XCTAssertEqual(parts.firstFramePTS, 12.5)
        XCTAssertEqual(parts.events.map(\.type), ["snapshot"])
    }

    // Spec: crash-safe-recording R3, R6
    func testRebuiltLayersKeepTimeOrderAndTheSnapshotFirst() {
        let lines = [
            LayerStore.headerEvent(canvas: LayerSize(width: 1280, height: 720), frameRate: 24),
            LayerStore.firstFrameEvent(seconds: 3),
            LayerEvent(t: 0, type: "snapshot", fields: ["shape": .string("full")]),
            LayerEvent(t: 9, type: "pause"),
            LayerEvent(t: 4, type: "scene", fields: ["shape": .string("split")]),
            LayerEvent(t: 4, type: "layout"),
        ]
        let doc = LayerRecovery.document(take: "T.mp4", lines: lines, files: [], fallbackCanvas: nil, fallbackFrameRate: nil)
        XCTAssertEqual(doc?.events.map(\.type), ["snapshot", "scene", "layout", "pause"])
        XCTAssertEqual(doc?.canvas, LayerSize(width: 1280, height: 720))
        XCTAssertEqual(doc?.frameRate, 24)
        XCTAssertEqual(doc?.firstFramePTS, 3)
        XCTAssertEqual(doc?.take, "T.mp4")
    }

    // Spec: crash-safe-recording R6
    func testRebuiltLayersListReadableFilesAsOkAndUnreadableAsFailed() {
        let header = LayerStore.headerEvent(canvas: LayerSize(width: 100, height: 50), frameRate: 30)
        let files = [LayerFileFact(name: "screen.mp4", seconds: 8.1), LayerFileFact(name: "camera.mov", seconds: nil)]
        let doc = LayerRecovery.document(take: "T.mp4", lines: [header], files: files, fallbackCanvas: nil, fallbackFrameRate: nil)
        XCTAssertEqual(doc?.tracks.screen?.status, "ok")
        XCTAssertEqual(doc?.tracks.screen?.file, "screen.mp4")
        XCTAssertEqual(doc?.tracks.camera?.status, "failed")
        XCTAssertEqual(doc?.tracks.camera?.alpha, true)
        XCTAssertNotNil(doc?.tracks.camera?.reason)
    }

    // Spec: crash-safe-recording R6
    func testSplitCameraFilesRecoverAsPlainCameraWithItsMask() {
        let header = LayerStore.headerEvent(canvas: LayerSize(width: 100, height: 50), frameRate: 30)
        let files = [LayerFileFact(name: "camera.mp4", seconds: 5), LayerFileFact(name: "mask.mp4", seconds: 5)]
        let doc = LayerRecovery.document(take: "T.mp4", lines: [header], files: files, fallbackCanvas: nil, fallbackFrameRate: nil)
        XCTAssertEqual(doc?.tracks.camera?.file, "camera.mp4")
        XCTAssertEqual(doc?.tracks.camera?.alpha, false)
        XCTAssertEqual(doc?.tracks.camera?.maskFile, "mask.mp4")
        XCTAssertNil(doc?.tracks.screen)
    }

    // Spec: crash-safe-recording R6
    func testAFileFromBeforeTheHeaderUsesTheFallbackOrIsLeftAlone() {
        let lines = [LayerEvent(t: 0, type: "snapshot")]
        let fallback = LayerRecovery.document(take: "T.mp4", lines: lines, files: [], fallbackCanvas: LayerSize(width: 640, height: 360), fallbackFrameRate: 30)
        XCTAssertEqual(fallback?.canvas, LayerSize(width: 640, height: 360))
        XCTAssertEqual(fallback?.firstFramePTS, 0)
        XCTAssertNil(LayerRecovery.document(take: "T.mp4", lines: lines, files: [], fallbackCanvas: nil, fallbackFrameRate: nil))
    }

    // Spec: crash-safe-recording R6
    func testALiveFileSurvivesBeingRead() {
        let folder = temp()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(LayerStore.liveName)
        LayerStore.appendLine(LayerStore.headerEvent(canvas: LayerSize(width: 10, height: 10), frameRate: 30), to: url)
        LayerStore.appendLine(LayerEvent(t: 0, type: "snapshot"), to: url)
        // A line cut in half by the crash is skipped, the rest still reads.
        let handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd(); try? handle?.write(contentsOf: Data("{\"t\":1,\"ty".utf8)); try? handle?.close()
        let parts = LayerRecovery.split(LayerStore.readLines(url))
        XCTAssertEqual(parts.events.count, 1)
        XCTAssertEqual(parts.canvas?.width, 10)
    }

    // Spec: crash-safe-recording R7
    func testVoicesListIsRebuiltFromTheFiles() {
        let files = [VoiceFileFact(file: "Priya.m4a", seconds: 61.5), VoiceFileFact(file: "Sam (you).m4a", seconds: 62),
                     VoiceFileFact(file: "Priya (2).m4a", seconds: 3)]
        let entries = VoiceRecovery.entries(files: files, existing: [])
        XCTAssertEqual(entries.map(\.file), ["Sam (you).m4a", "Priya.m4a", "Priya (2).m4a"])
        XCTAssertEqual(entries.first?.name, "Sam")
        XCTAssertEqual(entries.first?.secondsHeard, 62)
        XCTAssertEqual(entries.last?.name, "Priya")
        XCTAssertEqual(entries.last?.userID, 0)
    }

    // Spec: crash-safe-recording R7
    func testAnExistingEntryWinsAndAMissingFileIsDropped() {
        let existing = [VoiceEntry(name: "Priya Rao", userID: 7, file: "Priya.m4a", firstHeardMs: 900, secondsHeard: 40),
                        VoiceEntry(name: "Gone", userID: 8, file: "Gone.m4a", firstHeardMs: 0, secondsHeard: 1)]
        let entries = VoiceRecovery.entries(files: [VoiceFileFact(file: "Priya.m4a", seconds: 61)], existing: existing)
        XCTAssertEqual(entries, [existing[0]])
    }

    // Spec: crash-safe-recording R7
    func testUnreadableVoiceFilesAreNotListed() {
        XCTAssertTrue(VoiceRecovery.entries(files: [VoiceFileFact(file: "A.m4a", seconds: nil)], existing: []).isEmpty)
    }

    // Spec: crash-safe-recording R5
    func testWhichTakesNeedRecovery() {
        var f = RecoveryFacts()
        XCTAssertFalse(CrashRecoveryRules.needsRecovery(f), "a finished take is never touched")
        f.hasMarker = true
        XCTAssertTrue(CrashRecoveryRules.needsRecovery(f))
        f.markerOwnerRuns = true
        XCTAssertFalse(CrashRecoveryRules.needsRecovery(f), "a running process owns it")
        f = RecoveryFacts(); f.chatLines = true
        XCTAssertTrue(CrashRecoveryRules.needsRecovery(f))
        f.chatFinal = true
        XCTAssertFalse(CrashRecoveryRules.needsRecovery(f))
        f = RecoveryFacts(); f.layersLive = true
        XCTAssertTrue(CrashRecoveryRules.needsRecovery(f))
        f.layersFinal = true
        XCTAssertFalse(CrashRecoveryRules.needsRecovery(f))
        f = RecoveryFacts(); f.voiceFiles = true
        XCTAssertTrue(CrashRecoveryRules.needsRecovery(f))
        f.voicesList = true
        XCTAssertFalse(CrashRecoveryRules.needsRecovery(f))
    }

    // Spec: crash-safe-recording R5
    func testLeftoversOfARunningProcessAreNotRecoveredEither() {
        var f = RecoveryFacts(); f.hasMarker = true; f.markerOwnerRuns = true; f.chatLines = true; f.layersLive = true
        XCTAssertFalse(CrashRecoveryRules.needsRecovery(f))
    }

    // Spec: crash-safe-recording R4
    func testEventsAreSavedEveryFiveSecondsWhenChanged() {
        XCTAssertEqual(CrashRecoveryRules.eventsFlushSeconds, 5)
        XCTAssertFalse(CrashRecoveryRules.shouldFlushEvents(changed: false, secondsSinceLast: 60))
        XCTAssertFalse(CrashRecoveryRules.shouldFlushEvents(changed: true, secondsSinceLast: 4.9))
        XCTAssertTrue(CrashRecoveryRules.shouldFlushEvents(changed: true, secondsSinceLast: 5))
    }

    // Spec: crash-safe-recording R9
    func testTheLogSentenceNamesTheTakeAndWhatWasKept() {
        XCTAssertEqual(CrashRecoveryRules.recoveredNote, "Recovered after the app stopped unexpectedly")
        XCTAssertEqual(CrashRecoveryRules.logSentence(take: "T.mp4", seconds: 61.4),
                       "Recovered after the app stopped unexpectedly: T.mp4 (about 61 s kept).")
        XCTAssertEqual(CrashRecoveryRules.logSentence(take: "T.mp4", seconds: nil),
                       "Recovered after the app stopped unexpectedly: T.mp4 (the video could not be read; it is left as it is).")
    }

    // Spec: crash-safe-recording R10
    func testRecoveryMayRemoveOnlyTheLiveFiles() {
        XCTAssertEqual(Set(CrashRecoveryRules.removableAfterRecovery),
                       ["take-in-progress.json", "layers.jsonl", "chat.jsonl", "pending-clips.json"])
        for name in CrashRecoveryRules.removableAfterRecovery {
            XCTAssertFalse(name.hasSuffix(".mp4") || name.hasSuffix(".mov") || name.hasSuffix(".m4a"))
        }
    }
}
