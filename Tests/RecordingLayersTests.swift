import CoreMedia
import XCTest

// Spec: recording-layers. Pure parts only: the setting rule, folder names, the
// encoder numbers, the plate geometry, the frame gate, the scene and its
// timeline, and the files they write. The writers and the stage hooks are
// measured by scripts/measure-layers.sh and need a real take.

final class LayerRulesTests: XCTestCase {
    // Spec: recording-layers R1.1
    func testSettingDefaultsOffAndIsDeclaredOnce() {
        let d = UserDefaults(suiteName: "layers-\(UUID().uuidString)")!
        XCTAssertEqual(SavedSettings.saveLayersForEditing.load(from: d), false)
        XCTAssertEqual(SavedSettings.saveLayersForEditing.info.key, "saveLayersForEditing")
        XCTAssertTrue(SavedSettings.all.contains { $0.key == "saveLayersForEditing" })
    }

    // Spec: recording-layers R2.1, R2.2
    func testLayersNeedTheSettingAFullTakeAndASource() {
        XCTAssertTrue(LayerRules.wantsLayers(setting: true, fullTake: true, hasLayerSource: true))
        XCTAssertFalse(LayerRules.wantsLayers(setting: false, fullTake: true, hasLayerSource: true))
        XCTAssertFalse(LayerRules.wantsLayers(setting: true, fullTake: false, hasLayerSource: true))
        XCTAssertFalse(LayerRules.wantsLayers(setting: true, fullTake: true, hasLayerSource: false))
    }

    // Spec: recording-layers R3.1, R3.2
    func testFolderIsNamedAfterTheTakeBesideIt() {
        let take = URL(fileURLWithPath: "/tmp/s/2026-11-29 10-00-00.mp4")
        XCTAssertEqual(LayerStore.folder(for: take).path, "/tmp/s/2026-11-29 10-00-00 layers")
        XCTAssertEqual([LayerStore.screenName, LayerStore.cameraAlphaName, LayerStore.cameraName, LayerStore.maskName,
                        LayerStore.documentName, LayerStore.liveName],
                       ["screen.mp4", "camera.mov", "camera.mp4", "mask.mp4", "layers.json", "layers.jsonl"])
    }

    // Spec: recording-layers R3.4
    func testALayersFolderIsNeverATake() {
        XCTAssertTrue(LayerStore.isLayersFolder(name: "2026-11-29 10-00-00 layers"))
        XCTAssertFalse(LayerStore.isLayersFolder(name: "2026-11-29 10-00-00.mp4"))
        // Its files are all one level down, so a shallow scan never meets them.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("layers-scan-\(UUID().uuidString)")
        let take = dir.appendingPathComponent("T.mp4")
        let folder = LayerStore.folder(for: take)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data([1]).write(to: take)
        try? Data([1]).write(to: folder.appendingPathComponent("screen.mp4"))
        let shallow = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        XCTAssertEqual(shallow.filter { $0.pathExtension == "mp4" }.map(\.lastPathComponent), ["T.mp4"])
        try? FileManager.default.removeItem(at: dir)
    }

    // Spec: recording-layers R10.2
    func testBelowTwoGigabytesFreeStopsLayers() {
        XCTAssertEqual(LayerRules.minimumFreeBytes, 2_000_000_000)
        XCTAssertEqual(LayerRules.diskCheckSeconds, 5)
        XCTAssertTrue(LayerRules.isLowDisk(freeBytes: 1_999_999_999))
        XCTAssertFalse(LayerRules.isLowDisk(freeBytes: 2_000_000_000))
        XCTAssertFalse(LayerRules.isLowDisk(freeBytes: nil))
    }

    // Spec: recording-layers R10.1, R10.2
    func testLogSentencesAreOnePlainSentence() {
        let failed = LayerRules.failureSentence(layer: "screen", reason: "the writer failed")
        XCTAssertEqual(failed, "The screen layer stopped (the writer failed); the recording and the other files carry on.")
        let low = LayerRules.lowDiskSentence
        XCTAssertEqual(low, "The layers stopped because under 2 GB of disk is left; the recording carries on.")
        for s in [failed, low] {
            XCTAssertFalse(s.contains("\u{2014}"), "no em dashes")
            XCTAssertEqual(s.filter { $0 == "." }.count, 1)
        }
    }
}

final class LayerEncoderRulesTests: XCTestCase {
    // Spec: recording-layers R4.2, R5.1
    func testBitratesAndPeaks() {
        XCTAssertEqual(LayerEncoderRules.screen.averageBitrate, 4_000_000)
        XCTAssertEqual(LayerEncoderRules.screen.peakBitrate, 8_000_000)
        XCTAssertEqual(LayerEncoderRules.camera.averageBitrate, 5_000_000)
        XCTAssertEqual(LayerEncoderRules.camera.peakBitrate, 8_000_000)
        XCTAssertEqual(LayerEncoderRules.screen.dataRateLimit.bytes, 1_000_000)
        XCTAssertEqual(LayerEncoderRules.screen.dataRateLimit.seconds, 1)
        XCTAssertEqual(LayerEncoderRules.camera.targetQualityForAlpha, 0.8, accuracy: 0.001)
    }

    // Spec: recording-layers R4.2 (crash safety: keyframe = fragment, no B-frames)
    func testKeyframeEqualsFragmentAndNoReordering() {
        for p in [LayerEncoderRules.screen, LayerEncoderRules.camera, LayerEncoderRules.cameraPlain, LayerEncoderRules.mask] {
            XCTAssertEqual(p.keyframeSeconds, p.fragmentSeconds)
            XCTAssertEqual(p.keyframeSeconds, 2)
            XCTAssertFalse(p.allowsReordering)
            XCTAssertEqual(p.keyframeSeconds, StageEncoderRules.keyframeSeconds)
            XCTAssertEqual(p.fragmentSeconds, StageEncoderRules.fragmentSeconds)
        }
    }

    // Spec: recording-layers R4.2, R5.1
    func testCodecsAndContainers() {
        XCTAssertEqual(LayerEncoderRules.screen.codec, .hevc)
        XCTAssertEqual(LayerEncoderRules.screen.fileName, "screen.mp4")
        XCTAssertEqual(LayerEncoderRules.camera.codec, .hevcWithAlpha)
        XCTAssertEqual(LayerEncoderRules.camera.fileName, "camera.mov")
        XCTAssertTrue(LayerEncoderRules.camera.straightAlpha)
        XCTAssertEqual(LayerEncoderRules.cameraPlain.codec, .h264)
        XCTAssertEqual(LayerEncoderRules.cameraPlain.fileName, "camera.mp4")
        XCTAssertEqual(LayerEncoderRules.mask.fileName, "mask.mp4")
    }

    // Spec: recording-layers R5.2
    func testCameraFormatNeedsHardwareAndStraightAlpha() {
        XCTAssertEqual(LayerEncoderRules.cameraFormat(hardwareAlpha: true, straightAlphaKept: true), .alphaMovie)
        XCTAssertEqual(LayerEncoderRules.cameraFormat(hardwareAlpha: false, straightAlphaKept: true), .splitMovies)
        XCTAssertEqual(LayerEncoderRules.cameraFormat(hardwareAlpha: true, straightAlphaKept: false), .splitMovies)
        XCTAssertEqual(LayerEncoderRules.cameraFormat(hardwareAlpha: false, straightAlphaKept: false), .splitMovies)
    }
}

final class LayerPlateGeometryTests: XCTestCase {
    private let canvas = CGSize(width: 1920, height: 1080)

    // Spec: recording-layers R4.1
    func testSixteenByNineFillsTheCanvas() {
        XCTAssertEqual(LayerPlateGeometry.plateRect(sourceSize: CGSize(width: 2560, height: 1440), canvas: canvas),
                       CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    // Spec: recording-layers R4.1 (margin 0, aspect-fit, even for a window)
    func testOtherShapesFitWithNoMargin() {
        let tall = LayerPlateGeometry.plateRect(sourceSize: CGSize(width: 1000, height: 1000), canvas: canvas)!
        XCTAssertEqual(tall, CGRect(x: 420, y: 0, width: 1080, height: 1080))
        let wide = LayerPlateGeometry.plateRect(sourceSize: CGSize(width: 2000, height: 500), canvas: canvas)!
        XCTAssertEqual(wide.width, 1920, accuracy: 0.001)
        XCTAssertEqual(wide.height, 480, accuracy: 0.001)
        XCTAssertEqual(wide.minY, 300, accuracy: 0.001)
    }

    // Spec: recording-layers R4.1
    func testNoSourceYieldsNoRect() {
        XCTAssertNil(LayerPlateGeometry.plateRect(sourceSize: nil, canvas: canvas))
        XCTAssertNil(LayerPlateGeometry.plateRect(sourceSize: CGSize(width: 0, height: 10), canvas: canvas))
    }

    // Spec: recording-layers R4.1: the plate and the composite show the same picture, only scaled.
    func testPlateToContentScale() {
        let plate = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let content = CGRect(x: 100, y: 50, width: 960, height: 540)
        XCTAssertEqual(LayerPlateGeometry.scale(plate: plate, content: content), 0.5, accuracy: 0.0001)
        XCTAssertEqual(LayerPlateGeometry.scale(plate: .zero, content: content), 1)
    }
}

final class LayerFrameGateTests: XCTestCase {
    // Spec: recording-layers R7.1
    func testDropsBeforeTheFirstFrameAndWhileItIsUnknown() {
        XCTAssertEqual(LayerFrameGate.decide(mapped: 1.0, first: nil, inFlight: 0, unchanged: false, haveLast: false),
                       .drop(.noFirstFrame))
        XCTAssertEqual(LayerFrameGate.decide(mapped: 4.9, first: 5.0, inFlight: 0, unchanged: false, haveLast: false),
                       .drop(.beforeFirstFrame))
        XCTAssertEqual(LayerFrameGate.decide(mapped: 5.0, first: 5.0, inFlight: 0, unchanged: false, haveLast: false),
                       .encode)
    }

    // Spec: recording-layers R7.2
    func testDropsInsideAPause() {
        XCTAssertEqual(LayerFrameGate.decide(mapped: nil, first: 5.0, inFlight: 0, unchanged: true, haveLast: true),
                       .drop(.paused))
    }

    // Spec: recording-layers R4.3, R5.4
    func testUnchangedInputRepeatsTheLastPictureOnlyWhenThereIsOne() {
        XCTAssertEqual(LayerFrameGate.decide(mapped: 6, first: 5, inFlight: 0, unchanged: true, haveLast: true), .reuse)
        XCTAssertEqual(LayerFrameGate.decide(mapped: 6, first: 5, inFlight: 0, unchanged: true, haveLast: false), .encode)
        XCTAssertEqual(LayerFrameGate.decide(mapped: 6, first: 5, inFlight: 0, unchanged: false, haveLast: true), .encode)
    }

    // Spec: recording-layers R10.3
    func testAtMostTwoInFlight() {
        XCTAssertEqual(LayerRules.maxInFlight, 2)
        XCTAssertEqual(LayerFrameGate.decide(mapped: 6, first: 5, inFlight: 1, unchanged: false, haveLast: true), .encode)
        XCTAssertEqual(LayerFrameGate.decide(mapped: 6, first: 5, inFlight: 2, unchanged: false, haveLast: true), .drop(.busy))
        XCTAssertEqual(LayerFrameGate.decide(mapped: 6, first: 5, inFlight: 2, unchanged: true, haveLast: true), .drop(.busy))
    }

    // Spec: recording-layers R6.1, R6.2
    func testCameraAlphaIsTransparentWhenTheCameraIsNotInThePicture() {
        // Only me or Off: showsCamera is false. Nothing of the camera is written, whatever else is true.
        XCTAssertEqual(LayerFrameGate.cameraAlpha(showsCamera: false, hasPixels: true, alphaMode: "none", hasMask: true), .transparent)
        XCTAssertEqual(LayerFrameGate.cameraAlpha(showsCamera: false, hasPixels: true, alphaMode: "cutout", hasMask: true), .transparent)
        XCTAssertTrue(LayerFrameGate.blanksCamera(showsCamera: false))
        XCTAssertFalse(LayerFrameGate.blanksCamera(showsCamera: true))
        // No camera frame yet.
        XCTAssertEqual(LayerFrameGate.cameraAlpha(showsCamera: true, hasPixels: false, alphaMode: "none", hasMask: false), .transparent)
    }

    // Spec: recording-layers R5.1, R6.2
    func testCameraAlphaFollowsTheLook() {
        XCTAssertEqual(LayerFrameGate.cameraAlpha(showsCamera: true, hasPixels: true, alphaMode: "none", hasMask: false), .opaque)
        XCTAssertEqual(LayerFrameGate.cameraAlpha(showsCamera: true, hasPixels: true, alphaMode: "cutout", hasMask: true), .mask)
        XCTAssertEqual(LayerFrameGate.cameraAlpha(showsCamera: true, hasPixels: true, alphaMode: "backgroundEffect", hasMask: true), .mask)
        // The look removes the background and found nobody: nothing, not the room.
        XCTAssertEqual(LayerFrameGate.cameraAlpha(showsCamera: true, hasPixels: true, alphaMode: "cutout", hasMask: false), .transparent)
    }
}

final class LayerSceneTests: XCTestCase {
    private func make(_ scene: StageScene, content: CGRect? = CGRect(x: 0, y: 0, width: 1920, height: 1080),
                      camera: CGRect? = CGRect(x: 1400, y: 700, width: 360, height: 360),
                      screen: CGSize? = CGSize(width: 1920, height: 1080),
                      cameraSize: CGSize? = CGSize(width: 1920, height: 1080),
                      whiteboard: Bool = false, marks: Bool = false) -> LayerScene {
        LayerScene(scene: scene, contentRect: content, cameraRect: camera, screenSize: screen, cameraSize: cameraSize,
                   whiteboardMode: whiteboard, marksPresent: marks, canvas: CGSize(width: 1920, height: 1080))
    }

    // Spec: recording-layers R8.1
    func testSceneCarriesTheLayoutNumbers() {
        var s = StageScene()
        s.layout.shape = .roundedRectangle
        s.layout.widthFraction = 0.3
        s.layout.showsCamera = true
        s.layout.mirrorsCamera = false
        s.liveSlot = 1
        s.background = .blur
        s.backgroundImage = "studio"
        let l = make(s, marks: true)
        XCTAssertEqual(l.shape, "roundedRectangle")
        XCTAssertEqual(l.cameraShape, "roundedRectangle")
        XCTAssertEqual(l.presenceBox.widthFraction, 0.3)
        XCTAssertTrue(l.showsContent); XCTAssertTrue(l.showsCamera); XCTAssertFalse(l.mirrorsCamera)
        XCTAssertEqual(l.removal, "automatic")
        XCTAssertEqual(l.background, "Blur")
        XCTAssertEqual(l.backgroundImage, "studio")
        XCTAssertEqual(l.liveSlot, 1)
        XCTAssertTrue(l.marksPresent)
        XCTAssertEqual(l.plateRect, LayerRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(l.screenSourceSize, LayerSize(width: 1920, height: 1080))
        XCTAssertNil(l.fade)
    }

    // Spec: recording-layers R8.1: alpha modes
    func testAlphaModeFollowsTheLook() {
        var s = StageScene()
        s.layout.shape = .circle
        XCTAssertEqual(make(s).alpha, "none")
        s.background = .blur
        XCTAssertEqual(make(s).alpha, "backgroundEffect")
        s.layout.shape = .cutout
        XCTAssertEqual(make(s).alpha, "cutout", "Cutout takes its own removal; the background effect is ignored")
        s.removal = .greenScreen
        XCTAssertEqual(make(s).alpha, "none", "a green screen is keyed later from the raw pixels")
        s.layout.shape = .presenterLarge
        s.removal = .automatic
        XCTAssertEqual(make(s).alpha, "cutout")
    }

    // Spec: recording-layers R8.1: the round bubble crops the camera to a centred square.
    func testCameraSourceRectIsTheCropTheLookTook() {
        var s = StageScene()
        s.layout.shape = .circle
        let l = make(s, cameraSize: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(l.cameraSourceRect, LayerRect(x: 420, y: 0, width: 1080, height: 1080))
        s.layout.shape = .square
        XCTAssertEqual(make(s).cameraSourceRect, LayerRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertNil(make(s, cameraSize: nil).cameraSourceRect)
    }

    // Spec: recording-layers R8.1: a crossfade is part of the scene, in steps.
    func testFadeIsRoundedSoItDoesNotWriteAnEventPerTick() {
        var s = StageScene()
        s.fade = (outgoing: 2, progress: 0.4123)
        XCTAssertEqual(make(s).fade, LayerFade(outgoing: 2, progress: 0.4))
    }

    // Spec: recording-layers R8.1, R9.2
    func testSceneRoundTripsThroughJSON() throws {
        var s = StageScene()
        s.layout.shape = .cutout
        let l = make(s, marks: true)
        let back = try JSONDecoder().decode(LayerScene.self, from: JSONEncoder().encode(l))
        XCTAssertEqual(back, l)
    }

    // Spec: recording-layers R6.1: with the camera out of the picture the scene says so.
    func testOnlyMeAndOffShowNoCamera() {
        var s = StageScene()
        s.layout.showsCamera = false
        s.layout.mirrorsCamera = true
        let l = make(s, camera: nil)
        XCTAssertFalse(l.showsCamera)
        XCTAssertTrue(l.mirrorsCamera)
        XCTAssertNil(l.cameraRect)
    }
}

final class LayerTimelineTests: XCTestCase {
    private func scene(_ edit: (inout StageScene) -> Void = { _ in }, marks: Bool = false) -> LayerScene {
        var s = StageScene()
        edit(&s)
        return LayerScene(scene: s, contentRect: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                          cameraRect: CGRect(x: 1400, y: 700, width: 360, height: 360),
                          screenSize: CGSize(width: 1920, height: 1080), cameraSize: CGSize(width: 1920, height: 1080),
                          whiteboardMode: false, marksPresent: marks, canvas: CGSize(width: 1920, height: 1080))
    }

    // Spec: recording-layers R8.1
    func testFirstEventIsAFullSnapshotAtZero() throws {
        var t = LayerTimeline()
        let e = try XCTUnwrap(t.observe(scene(), at: 0.033))
        XCTAssertEqual(e.type, "snapshot")
        XCTAssertEqual(e.t, 0, "the snapshot is at 0 whatever the first tick's time")
        for key in ["shape", "cameraShape", "presenceBox", "showsContent", "showsCamera", "mirrorsCamera",
                    "contentIsWholeDisplay", "removal", "background", "backgroundImage", "liveSlot",
                    "contentRect", "cameraRect", "plateRect", "screenSourceSize", "cameraSourceSize",
                    "cameraSourceRect", "whiteboardMode", "marksPresent", "alpha"] {
            XCTAssertNotNil(e.fields[key], "snapshot lacks \(key)")
        }
    }

    // Spec: recording-layers R8.1
    func testUnchangedTicksWriteNothingAndChangesWriteOnlyTheChangedFields() throws {
        var t = LayerTimeline()
        _ = t.observe(scene(), at: 0)
        XCTAssertNil(t.observe(scene(), at: 0.033))
        let moved = scene { $0.layout.rightInset = 0.2 }
        let e = try XCTUnwrap(t.observe(moved, at: 2.5))
        XCTAssertEqual(e.type, "scene")
        XCTAssertEqual(e.t, 2.5)
        XCTAssertEqual(Set(e.fields.keys), ["presenceBox"])
        let marked = scene({ $0.layout.rightInset = 0.2 }, marks: true)
        let m = try XCTUnwrap(t.observe(marked, at: 3))
        XCTAssertEqual(Set(m.fields.keys), ["marksPresent"])
        XCTAssertEqual(t.events.count, 3)
    }

    // Spec: recording-layers R8.3: events from the coordinator merge in time order.
    func testCoordinatorEventsMergeByTimeAndKeepArrivalOrderOnTies() {
        var t = LayerTimeline()
        _ = t.observe(scene(), at: 0)
        _ = t.add(type: "share", fields: ["label": .string("Keynote")], at: 10)
        _ = t.add(type: "cameraState", fields: ["name": .string("Only me")], at: 4)
        _ = t.add(type: "videoStopped", fields: ["stopped": .bool(true)], at: 10)
        _ = t.observe(scene { $0.layout.shape = .square }, at: 7)
        XCTAssertEqual(t.events.map(\.type), ["snapshot", "cameraState", "scene", "share", "videoStopped"])
        XCTAssertEqual(t.events.map(\.t), [0, 4, 7, 10, 10])
    }

    // Spec: recording-layers R8.3: an event that arrives before the first frame still sits after the snapshot.
    func testSnapshotIsAlwaysFirst() {
        var t = LayerTimeline()
        _ = t.add(type: "layoutSwitched", fields: ["name": .string("Talk")], at: 0)
        _ = t.observe(scene(), at: 0.5)
        XCTAssertEqual(t.events.map(\.type), ["snapshot", "layoutSwitched"])
    }

    // Spec: recording-layers R7.3, R8.2: a tick's time is its mapped time minus the first frame, pauses removed.
    func testTimeIsMappedMinusFirstWithPausesRemoved() {
        let clock = PauseClock()
        clock.pause(at: 10); clock.resume(at: 12)
        let first = CMTime(seconds: 5, preferredTimescale: 600)
        let host = CMTime(seconds: 13, preferredTimescale: 600)
        let moved = clock.offset(at: host.seconds)!
        let mapped = PauseClock.shifted(host, by: moved)
        XCTAssertEqual(LayerTimeline.time(mapped: mapped, first: first), 6, accuracy: 0.001)
        XCTAssertNil(clock.offset(at: 11), "a tick inside the pause is dropped before it reaches the timeline")
    }

    // Spec: recording-layers R8.4
    func testSceneAtFoldsTheChanges() throws {
        var t = LayerTimeline()
        _ = t.observe(scene(), at: 0)
        _ = t.observe(scene { $0.layout.shape = .square }, at: 5)
        _ = t.observe(scene { $0.layout.shape = .square; $0.layout.showsCamera = false }, at: 9)
        XCTAssertNil(LayerTimeline().scene(at: 1))
        XCTAssertEqual(try XCTUnwrap(t.scene(at: 0)).shape, "roundedRectangle")
        XCTAssertEqual(try XCTUnwrap(t.scene(at: 4.99)).shape, "roundedRectangle")
        XCTAssertEqual(try XCTUnwrap(t.scene(at: 5)).shape, "square")
        XCTAssertTrue(try XCTUnwrap(t.scene(at: 8)).showsCamera)
        XCTAssertFalse(try XCTUnwrap(t.scene(at: 100)).showsCamera)
    }

    // Spec: recording-layers R8.5: every event is one line as it happens; the final file is sorted and decodes back.
    func testLiveLinesAndTheFinalDocument() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("layers-doc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var t = LayerTimeline()
        let live = dir.appendingPathComponent(LayerStore.liveName)
        for e in [t.observe(scene(), at: 0), t.add(type: "share", fields: ["label": .string("Keynote")], at: 3),
                  t.add(type: "pausedHere", fields: ["paused": .bool(true)], at: 1)].compactMap({ $0 }) {
            XCTAssertTrue(LayerStore.appendLine(e, to: live))
        }
        let lines = try String(contentsOf: live, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(LayerStore.readLines(live).map(\.type), ["snapshot", "share", "pausedHere"], "the live file is in arrival order")

        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 12.5)
        doc.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hevc", size: LayerSize(width: 1920, height: 1080),
                                           frames: 100, repeated: 10, dropped: 2, status: "ok")
        doc.tracks.camera = LayerTrackInfo(file: "camera.mov", codec: "hevcWithAlpha", alpha: true,
                                           size: LayerSize(width: 1920, height: 1080), status: "failed",
                                           reason: "the writer failed")
        doc.events = t.events
        XCTAssertEqual(doc.events.map(\.type), ["snapshot", "pausedHere", "share"])
        XCTAssertTrue(LayerStore.writeFinal(doc, in: dir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: live.path), "layers.jsonl is removed once layers.json is written")
        let back = try XCTUnwrap(LayerStore.readFinal(in: dir))
        XCTAssertEqual(back, doc)
        XCTAssertEqual(back.version, 1)
        XCTAssertEqual(back.clock, "seconds from the take's first frame, pauses removed")
    }

    // Spec: recording-layers R9: the schema's field names.
    func testDocumentFieldNames() throws {
        let doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "take", "canvas", "frameRate", "clock", "firstFramePTS", "tracks", "events"])
    }

    // Spec: recording-layers R8.3: an event reads as {t, type, ...fields}.
    func testEventEncodesFlat() throws {
        let e = LayerEvent(t: 3, type: "share", fields: ["label": .string("Keynote"), "following": .null])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(e)) as? [String: Any])
        XCTAssertEqual(object["t"] as? Double, 3)
        XCTAssertEqual(object["type"] as? String, "share")
        XCTAssertEqual(object["label"] as? String, "Keynote")
        XCTAssertTrue(object["following"] is NSNull)
        XCTAssertEqual(try JSONDecoder().decode(LayerEvent.self, from: JSONEncoder().encode(e)), e)
    }
}
