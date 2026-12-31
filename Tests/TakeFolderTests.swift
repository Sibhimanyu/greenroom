//
//  TakeFolderTests.swift
//  GreenroomTests
//
//  `TakeFolder`, the one owner of a take's files: the names, what a take can do, the recovery steps, and the runner against a
//  temp folder.
//

import XCTest

final class TakeFolderTests: XCTestCase {
    private let take = URL(fileURLWithPath: "/s/Morning.mp4")

    // Spec: studio-recording R64
    func testEverySidecarNameIsFixedInOnePlace() {
        let names = TakeFiles.Sidecar.allCases.map { TakeFiles.url($0, for: take).lastPathComponent }
        XCTAssertEqual(Set(names), ["Morning.chat.txt", "Morning.chat.json", "Morning.chat.jsonl", "Morning.reactions.json",
                                    "Morning.reactions.jsonl", "Morning.questions.json", "Morning.questions.jsonl", "Morning.layout.json", "Morning.layout.jsonl", "Morning.arrange.json",
                                    "Morning.timeline-edits.json", "Morning.edit.json", "Morning.clips.json", "Morning.events.json",
                                    "Morning.rooms-edit.json", "Morning.rooms-words.json"])
        XCTAssertEqual(TakeFiles.layersFolder(for: take).lastPathComponent, "Morning layers")
        XCTAssertEqual(TakeFiles.voicesFolder(for: take).lastPathComponent, "Morning voices")
        XCTAssertTrue(TakeFiles.isLayersFolder(name: "Morning layers"))
        XCTAssertEqual(TakeFiles.versionsFolder(for: take).lastPathComponent, "Morning.versions")
        XCTAssertEqual(TakeFiles.chatFolder(for: take).lastPathComponent, "Morning chat")
        XCTAssertEqual(TakeFiles.owned(by: take).count, 4 + TakeFiles.Sidecar.allCases.count)
    }

    // Spec: studio-recording R64
    func testTheStoresAskTheOwnerForTheirPaths() {
        XCTAssertEqual(ChatLogStore.linesURL(for: take), TakeFiles.url(.chatLines, for: take))
        XCTAssertEqual(ReactionLogStore.jsonURL(for: take), TakeFiles.url(.reactionsJSON, for: take))
        XCTAssertEqual(ProgramLayoutStore.linesURL(for: take), TakeFiles.url(.layoutLines, for: take))
        XCTAssertEqual(TakeArrangementStore.url(for: take), TakeFiles.url(.arrangement, for: take))
        XCTAssertEqual(TimelineEditsStore.url(for: take), TakeFiles.url(.removals, for: take))
        XCTAssertEqual(LayerStore.folder(for: take), TakeFiles.layersFolder(for: take))
        XCTAssertEqual(VoiceStore.folder(for: take), TakeFiles.voicesFolder(for: take))
        XCTAssertEqual(TakeMarkerStore.fileName, TakeFiles.markerName)
    }

    // Spec: studio-recording R64.5
    func testATakeWithNothingBesideItHasNoLayersAndItsOverlaysAreBurnedIn() {
        let c = TakeCapabilities.decide(manifest: TakeLayerManifest(document: nil, fileExists: { _ in true }), timeline: nil)
        XCTAssertEqual(c.layers, .none)
        XCTAssertFalse(c.hasLayoutTimeline)
        XCTAssertTrue(c.overlaysBurnedIn)
        XCTAssertFalse(c.canMoveCameras)
        XCTAssertFalse(c.canChangeCamera1Look)
        XCTAssertNil(c.cannotEditLine)
        XCTAssertEqual(c.availability, .notProgram)
    }

    // Spec: studio-recording R64.4
    func testATimelineThatSaysNotBurnedInWithoutLayersIsFlatOnly() {
        let c = TakeCapabilities.decide(manifest: TakeLayerManifest(document: nil, fileExists: { _ in true }),
                                        timeline: ProgramLayoutTimeline())
        XCTAssertTrue(c.hasLayoutTimeline)
        XCTAssertFalse(c.overlaysBurnedIn)
        XCTAssertEqual(c.availability, .flatOnly(TakeComposeRules.noLayersLine))
    }

    // Spec: crash-safe-recording R5
    func testRecoveryStepsFollowWhatIsLeftBesideTheTake() {
        XCTAssertEqual(TakeRecoveryPlan.steps(RecoveryFacts()), [])
        var f = RecoveryFacts(); f.layoutLines = true
        XCTAssertEqual(TakeRecoveryPlan.steps(f), [.finishLayout], "a crashed take's layout timeline is finalised")
        f.layoutFinal = true
        XCTAssertEqual(TakeRecoveryPlan.steps(f), [])
        f = RecoveryFacts(); f.reactionsLines = true
        XCTAssertEqual(TakeRecoveryPlan.steps(f), [.finishReactions], "a crashed take's reactions are finalised")
        f = RecoveryFacts(); f.hasMarker = true; f.chatLines = true; f.layersLive = true; f.voiceFiles = true
        f.layoutLines = true; f.reactionsLines = true
        XCTAssertEqual(TakeRecoveryPlan.steps(f),
                       [.finishChat, .adoptPendingClips, .rebuildLayers, .rebuildVoices, .finishLayout, .finishReactions])
        f.markerOwnerRuns = true
        XCTAssertEqual(TakeRecoveryPlan.steps(f), [], "a running process owns it")
    }

    // MARK: The runner against a temp folder

    private func tempTake() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("takefolder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("T.mp4")
        try Data("x".utf8).write(to: url)
        return url
    }

    // Spec: studio-recording R64
    func testReadingABareTakeGivesEmptyContents() throws {
        let c = TakeFolder.read(try tempTake())
        XCTAssertTrue(c.chat.isEmpty && c.voices.isEmpty && c.reactions.isEmpty && c.removals.isEmpty && c.arrangement.isEmpty)
        XCTAssertNil(c.layout)
        XCTAssertNil(c.composeSource)
        XCTAssertTrue(c.capabilities.overlaysBurnedIn)
    }

    // Spec: studio-recording R64
    func testLayoutAndRemovalsAreReadBackAndOwnedFilesAreListed() throws {
        let t = try tempTake()
        ProgramLayoutStore.begin(for: t)
        var edits = TimelineEdits(); edits.hide(entryID: "chat-a")
        TakeFolder.saveRemovals(edits, for: t)
        var a = TakeArrangement(); a.look = "Blur"
        TakeFolder.saveArrangement(a, for: t)
        XCTAssertTrue(TakeFolder.hasArrangement(t))
        let c = TakeFolder.read(t)
        XCTAssertEqual(c.layout?.overlaysBurnedIn, false)
        XCTAssertTrue(c.capabilities.hasLayoutTimeline)
        XCTAssertEqual(c.removals, edits)
        let owned = Set(TakeFolder.existingOwnedFiles(of: t).map(\.lastPathComponent))
        XCTAssertEqual(owned, ["T.layout.jsonl", "T.edit.json"], "the edit document is the take's only edit file; the older ones are gone")
    }

    // Spec: studio-recording R64
    func testLeftoversOfATakeWithNoPictureAreRemoved() throws {
        let t = try tempTake()
        ProgramLayoutStore.begin(for: t)
        ReactionLogStore.append(ReactionLogEntry(id: "r", sender: "A", glyph: "x", time: Date(), positionMs: 1), for: t)
        try FileManager.default.createDirectory(at: LayerStore.folder(for: t), withIntermediateDirectories: true)
        TakeFolder.removeRecordingLeftovers(of: t)
        XCTAssertTrue(TakeFolder.existingOwnedFiles(of: t).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: t.path), "the recorder removes the MP4 itself")
    }

    // Spec: crash-safe-recording R8
    func testFinishingLiveFilesTurnsLayoutAndReactionsIntoFinals() throws {
        let t = try tempTake()
        ProgramLayoutStore.begin(for: t)
        ReactionLogStore.append(ReactionLogEntry(id: "r", sender: "A", glyph: "x", time: Date(), positionMs: 1), for: t)
        ProgramLayoutStore.finish(nil, for: t)
        ReactionLogStore.finish([], for: t)
        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: TakeFiles.url(.layoutJSON, for: t).path))
        XCTAssertFalse(fm.fileExists(atPath: TakeFiles.url(.layoutLines, for: t).path))
        XCTAssertTrue(fm.fileExists(atPath: TakeFiles.url(.reactionsJSON, for: t).path))
        XCTAssertFalse(fm.fileExists(atPath: TakeFiles.url(.reactionsLines, for: t).path))
        XCTAssertEqual(TakeFolder.read(t).reactions.count, 1)
    }

    // Spec: studio-recording R64.7
    func testRemovingEditingFilesDeletesOnlyTheLayersAndTheArrangement() throws {
        let t = try tempTake()
        let fm = FileManager.default
        let layers = LayerStore.folder(for: t)
        try fm.createDirectory(at: layers, withIntermediateDirectories: true)
        try Data(count: 200_000).write(to: layers.appendingPathComponent("screen.mp4"))
        try Data(count: 100_000).write(to: layers.appendingPathComponent("camera.mov"))
        try Data("{}".utf8).write(to: layers.appendingPathComponent(LayerStore.documentName))
        ProgramLayoutStore.begin(for: t)
        var edits = TimelineEdits(); edits.hide(entryID: "chat-a")
        TakeFolder.saveRemovals(edits, for: t)
        var a = TakeArrangement(); a.look = "Blur"
        TakeFolder.saveArrangement(a, for: t)
        try fm.createDirectory(at: VoiceStore.folder(for: t), withIntermediateDirectories: true)
        XCTAssertTrue(TakeFolder.hasLayers(t))
        XCTAssertGreaterThanOrEqual(TakeFolder.layersSize(of: t), 300_000)

        let freed = TakeFolder.removeLayers(of: t)

        XCTAssertGreaterThanOrEqual(freed, 300_000)
        XCTAssertFalse(TakeFolder.hasLayers(t))
        XCTAssertFalse(fm.fileExists(atPath: layers.path))
        XCTAssertFalse(TakeFolder.hasArrangement(t), "camera moves mean nothing without layers")
        XCTAssertTrue(fm.fileExists(atPath: t.path), "the video stays")
        XCTAssertTrue(fm.fileExists(atPath: VoiceStore.folder(for: t).path))
        XCTAssertEqual(TakeFolder.read(t).removals, edits, "removed comments stay")
        XCTAssertNotNil(TakeFolder.read(t).layout)
        let c = TakeFolder.read(t).capabilities
        XCTAssertEqual(c.layers, .none)
        XCTAssertFalse(c.canMoveCameras)
        XCTAssertFalse(c.canChangeCamera1Look)
        XCTAssertEqual(TakeFolder.layersSize(of: t), 0)
    }

    // Spec: studio-recording R64.7
    func testRemovingEditingFilesOfATakeWithNoneChangesNothing() throws {
        let t = try tempTake()
        XCTAssertEqual(TakeFolder.layersSize(of: t), 0)
        XCTAssertEqual(TakeFolder.removeLayers(of: t), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: t.path))
    }
}

// Spec: studio-recording R64.1, R64.6, R64.7
final class TakeStoragePolicyTests: XCTestCase {
    // Spec: studio-recording R148.1 (supersedes R64.1's "a meeting takes none")
    func testEveryModeKeepsLayers() {
        for mode in [SessionMode.record, .stage, .meeting] {
            XCTAssertEqual(TakeLayerPolicy.layers(mode: mode, layerSource: true), .own)
            XCTAssertTrue(TakeLayerPolicy.wantsLayers(mode: mode, layerSource: true))
        }
    }

    func testNoLayerSourceMeansNoLayersInAnyMode() {
        XCTAssertEqual(TakeLayerPolicy.layers(mode: .record, layerSource: false), .none)
        XCTAssertEqual(TakeLayerPolicy.layers(mode: .meeting, layerSource: false), .none)
    }

    func testTheClipBufferSleepsWhileATakeRecordsAndNeverWhenDisarmed() {
        XCTAssertTrue(ClipBufferRules.encodesFrames(armed: true, takeRecording: false))
        XCTAssertFalse(ClipBufferRules.encodesFrames(armed: true, takeRecording: true), "a paused take is still a take")
        XCTAssertFalse(ClipBufferRules.encodesFrames(armed: false, takeRecording: false))
        XCTAssertTrue(ClipBufferRules.dropsBufferWhenTakeStarts(armed: true))
        XCTAssertFalse(ClipBufferRules.dropsBufferWhenTakeStarts(armed: false))
    }

    func testEditingFilesLineAndWords() {
        XCTAssertNil(EditingFilesRules.line(bytes: 0))
        XCTAssertEqual(EditingFilesRules.line(bytes: 3_200_000_000), "Editing files: 3.2 GB")
        XCTAssertTrue(EditingFilesRules.line(bytes: 450_000_000)?.hasSuffix("MB") ?? false)
        XCTAssertEqual(EditingFilesRules.confirmTitle, "Remove the editing files?")
        XCTAssertEqual(EditingFilesRules.message(hasArrangement: false),
                       "The video stays. You won't be able to move cameras or change the background afterwards.")
        XCTAssertTrue(EditingFilesRules.message(hasArrangement: true).hasSuffix("Camera moves you made are dropped too."))
        XCTAssertTrue(EditingFilesRules.shows(bytes: 10, isRecordingNow: false))
        XCTAssertFalse(EditingFilesRules.shows(bytes: 10, isRecordingNow: true))
        XCTAssertFalse(EditingFilesRules.shows(bytes: 0, isRecordingNow: false))
    }
}
