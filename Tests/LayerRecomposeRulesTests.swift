import CoreGraphics
import XCTest

/// The pure parts of "Edit from layers" (docs/specs/editor-layers.md).
final class LayerRecomposeRulesTests: XCTestCase {

    // MARK: Time map (R4)

    private func map(speed: [EditSpeedRange] = [], videoStart: Double = 0) -> LayerTimeMap {
        // The take's pieces: 0 to 4 and 6 to 10 of the MP4, then a joined clip's 5 s sits after (no piece here).
        LayerTimeMap(pieces: [.init(editedStart: 0, length: 4, sourceStart: 0),
                              .init(editedStart: 4, length: 4, sourceStart: 6)],
                     speed: speed, videoStart: videoStart)
    }

    func testPlainPiecesMapThroughTheCut() {
        // Spec: editor-layers R4.1
        let m = map()
        XCTAssertEqual(try XCTUnwrap(m.recordingTime(atFinal: 1)), 1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.recordingTime(atFinal: 4.5)), 6.5, accuracy: 1e-9)
    }

    func testABoundaryBelongsToTheLaterPiece() {
        // Spec: editor-layers R4.4
        XCTAssertEqual(try XCTUnwrap(map().recordingTime(atFinal: 4)), 6, accuracy: 1e-9)
    }

    func testAJoinedClipAndThePastTheEndHaveNoRecordingTime() {
        // Spec: editor-layers R4.2
        XCTAssertNil(map().recordingTime(atFinal: 8.5))
        XCTAssertNil(map().recordingTime(atFinal: 60))
    }

    func testSpeedIsUndoneBeforeTheLookup() {
        // Spec: editor-layers R4.1: edited 1 to 3 at 2x takes 1 s of final time.
        let m = map(speed: [EditSpeedRange(start: 1, end: 3, factor: 2)])
        XCTAssertEqual(try XCTUnwrap(m.recordingTime(atFinal: 0.5)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.recordingTime(atFinal: 1.5)), 2, accuracy: 1e-9)     // half way through the fast part
        XCTAssertEqual(try XCTUnwrap(m.recordingTime(atFinal: 2)), 3, accuracy: 1e-9)       // the fast part ends
        XCTAssertEqual(try XCTUnwrap(m.recordingTime(atFinal: 3.5)), 6.5, accuracy: 1e-9)   // edited 4.5 -> 6.5
    }

    func testSlowStretchAndTwoRanges() {
        // Spec: editor-layers R4.1
        let ranges = [EditSpeedRange(start: 0, end: 2, factor: 0.5), EditSpeedRange(start: 5, end: 7, factor: 4)]
        let m = LayerTimeMap(pieces: [.init(editedStart: 0, length: 20, sourceStart: 0)], speed: ranges, videoStart: 0)
        for edited in stride(from: 0.1, to: 19.0, by: 0.37) {
            let final = EditTimeline.finalTime(fromEdited: edited, ranges: ranges)
            XCTAssertEqual(m.editedTime(fromFinal: final), edited, accuracy: 1e-6, "round trip at \(edited)")
        }
    }

    func testVideoStartMovesTheClockAndNeverGoesNegative() {
        // Spec: editor-layers R4.1, R4.4
        let m = map(videoStart: 0.5)
        XCTAssertEqual(try XCTUnwrap(m.recordingTime(atFinal: 1)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.recordingTime(atFinal: 0.2)), 0, accuracy: 1e-9)
    }

    func testThePreviewMapIsTheFilesOwnTime() {
        // Spec: editor-layers R4.3
        let m = LayerTimeMap.whole(duration: 30, videoStart: 0.25)
        XCTAssertEqual(try XCTUnwrap(m.recordingTime(atFinal: 12)), 11.75, accuracy: 1e-9)
    }

    // MARK: The scene at a time (R5)

    private func scene(shape: StageLayout = StageLayout(), edit: (inout StageScene) -> Void = { _ in }) -> LayerScene {
        var s = StageScene()
        s.layout = shape
        edit(&s)
        return LayerScene(scene: s, contentRect: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                          cameraRect: CGRect(x: 1400, y: 700, width: 360, height: 360),
                          screenSize: CGSize(width: 1920, height: 1080), cameraSize: CGSize(width: 1920, height: 1080),
                          whiteboardMode: false, marksPresent: false, canvas: CGSize(width: 1920, height: 1080))
    }

    private func timeline() -> LayerTimeline {
        var t = LayerTimeline()
        t.observe(scene(), at: 0)
        t.observe(scene { $0.layout.shape = .square }, at: 5)
        t.add(type: "cameraState", fields: [:], at: 6)
        t.observe(scene { $0.layout.shape = .square; $0.layout.showsCamera = false }, at: 8)
        t.observe(scene(), at: 9.5)
        return t
    }

    func testIndexMatchesTheTimelineEverywhere() {
        // Spec: editor-layers R5.1
        let t = timeline()
        let index = LayerSceneIndex(events: t.events)
        let probes: [Double] = [0, 0.001, 4.999, 5, 5.001, 6, 7.9, 8, 8.0001, 9.4999, 9.5, 9.6, 100]
        for p in probes { XCTAssertEqual(index.scene(at: p), t.scene(at: p), "scene at \(p)") }
        XCTAssertEqual(index.scene(at: 5)?.shape, "square", "an event at exactly t applies")
        XCTAssertEqual(index.scene(at: 4.999)?.shape, "roundedRectangle")
    }

    func testAFrameTakesAChangeMadeJustAfterItsStamp() {
        // Spec: editor-layers R5.5: the event is stamped 5.0002, the frame it changed 5.0.
        var t = LayerTimeline()
        t.observe(scene(), at: 0)
        t.observe(scene { $0.layout.shape = .square }, at: 5.0002)
        let index = LayerSceneIndex(events: t.events)
        XCTAssertEqual(index.scene(forFrameAt: 5.0)?.shape, "square")
        XCTAssertEqual(index.scene(forFrameAt: 4.9667)?.shape, "roundedRectangle", "the frame before is not early")
        XCTAssertEqual(index.scene(forFrameAt: 4.9833)?.shape, "roundedRectangle", "a change a frame away is never taken early")
        XCTAssertEqual(index.scene(forFrameAt: 5.0334)?.shape, "square")
    }

    func testIndexBeforeTheSnapshotIsNil() {
        // Spec: editor-layers R5.1
        let index = LayerSceneIndex(events: timeline().events)
        XCTAssertNil(index.scene(at: -1))
        XCTAssertTrue(LayerSceneIndex(events: []).isEmpty)
        XCTAssertNil(LayerSceneIndex(events: []).scene(at: 3))
    }

    func testNoEditsChangeNothing() {
        // Spec: editor-layers R5.2, R11.1
        let s = scene()
        XCTAssertEqual(LayerOverrides.none.apply(to: s, at: 12), s)
    }

    func testSceneMappingCarriesTheLook() {
        // Spec: editor-layers R5.3
        var layout = StageLayout()
        layout.shape = .cutout
        layout.rightInset = 0.2
        layout.showsCamera = true
        let recorded = scene(shape: layout) { $0.removal = .greenScreen; $0.background = .blur; $0.backgroundImage = "forest"
            $0.contentIsWholeDisplay = false; $0.liveSlot = 1; $0.fade = (outgoing: 0, progress: 0.4) }
        let stage = LayerSceneMapping.stageScene(from: recorded)
        XCTAssertEqual(stage.layout, layout)
        XCTAssertEqual(stage.removal, .greenScreen)
        XCTAssertEqual(stage.background, .blur)
        XCTAssertEqual(stage.backgroundImage, "forest")
        XCTAssertFalse(stage.contentIsWholeDisplay)
        XCTAssertEqual(stage.liveSlot, 0, "the layers hold the live camera only")
        XCTAssertNil(stage.fade, "a crossfade rebuilds as a cut")
    }

    func testUnknownWordsFallBackToDefaults() {
        // Spec: editor-layers R5.4
        var recorded = scene()
        recorded.shape = "hexagon"; recorded.removal = "laser"; recorded.background = "sparkle"
        let stage = LayerSceneMapping.stageScene(from: recorded)
        XCTAssertEqual(stage.layout.shape, .circle)
        XCTAssertEqual(stage.removal, .automatic)
        XCTAssertEqual(stage.background, .normal)
    }

    // MARK: Pictures (R6)

    func testPlateCropIsInWholePixelsInCoreImageSpace() {
        // Spec: editor-layers R6.2: a 4:3 screen on a 1920x1080 plate, 240 px each side; top-left y 0.
        let rect = LayerPlateCrop.cropRect(plateRect: LayerRect(x: 240, y: 0, width: 1440, height: 1080),
                                           plateSize: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(rect, CGRect(x: 240, y: 0, width: 1440, height: 1080))
        // A short picture: top-left y 135 and 810 high becomes bottom-left y 135.
        let wide = LayerPlateCrop.cropRect(plateRect: LayerRect(x: 0, y: 135.4, width: 1920, height: 809.6),
                                           plateSize: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(wide, CGRect(x: 0, y: 135, width: 1920, height: 810))
    }

    func testPlateCropClampsAndHasNothingWithoutAScreen() {
        // Spec: editor-layers R6.2
        XCTAssertNil(LayerPlateCrop.cropRect(plateRect: nil, plateSize: CGSize(width: 1920, height: 1080)))
        XCTAssertNil(LayerPlateCrop.cropRect(plateRect: LayerRect(x: 0, y: 0, width: 0, height: 0),
                                             plateSize: CGSize(width: 1920, height: 1080)))
        let over = LayerPlateCrop.cropRect(plateRect: LayerRect(x: -3, y: -2, width: 1930, height: 1090),
                                           plateSize: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(over, CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    func testCameraFrameOfAnotherSizeIsCroppedBackCentred() {
        // Spec: editor-layers R6.4
        XCTAssertEqual(LayerCameraCrop.rect(file: CGSize(width: 1920, height: 1080), recorded: LayerSize(width: 1280, height: 720)),
                       CGRect(x: 320, y: 180, width: 1280, height: 720))
        XCTAssertNil(LayerCameraCrop.rect(file: CGSize(width: 1920, height: 1080), recorded: LayerSize(width: 1920, height: 1080)))
        XCTAssertNil(LayerCameraCrop.rect(file: CGSize(width: 1920, height: 1080), recorded: nil))
        XCTAssertNil(LayerCameraCrop.rect(file: CGSize(width: 1280, height: 720), recorded: LayerSize(width: 1920, height: 1080)),
                     "a recorded size larger than the file is the whole frame")
    }

    func testAlphaWordsDecideTheCameraUse() {
        // Spec: editor-layers R6.3
        XCTAssertEqual(LayerCameraUse.decide(alpha: "cutout", showsCamera: true), .cutout)
        XCTAssertEqual(LayerCameraUse.decide(alpha: "backgroundEffect", showsCamera: true), .backgroundEffect)
        XCTAssertEqual(LayerCameraUse.decide(alpha: "none", showsCamera: true), .raw)
        XCTAssertEqual(LayerCameraUse.decide(alpha: "cutout", showsCamera: false), .absent)
        XCTAssertEqual(LayerCameraUse.decide(alpha: "something new", showsCamera: true), .raw)
    }

    func testPremultiplyRule() {
        // Spec: editor-layers R6.3
        XCTAssertEqual(LayerCameraUse.premultiplied(200, alpha: 255), 200)
        XCTAssertEqual(LayerCameraUse.premultiplied(200, alpha: 0), 0)
        XCTAssertEqual(LayerCameraUse.premultiplied(200, alpha: 128), 100)
        XCTAssertEqual(LayerCameraUse.premultiplied(255, alpha: 1), 1)
    }

    // MARK: Finding the layers (R1)

    private func document(version: Int = LayerRules.schemaVersion, screen: String = "ok", camera: String = "ok",
                          mask: String? = nil, canvas: LayerSize = LayerSize(width: 1920, height: 1080)) -> LayerDocument {
        var doc = LayerDocument(take: "T.mp4", canvas: canvas, frameRate: 30, firstFramePTS: 0)
        doc.version = version
        doc.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hevc", status: screen)
        doc.tracks.camera = LayerTrackInfo(file: mask == nil ? "camera.mov" : "camera.mp4", codec: "hevcWithAlpha", status: camera, maskFile: mask)
        return doc
    }

    private let folder = URL(fileURLWithPath: "/tmp/T layers", isDirectory: true)

    private func decide(_ doc: LayerDocument?, folderExists: Bool = true, documentExists: Bool = true,
                        files: Set<String> = ["screen.mp4", "camera.mov", "camera.mp4", "mask.mp4"],
                        size: CGSize? = CGSize(width: 1920, height: 1080)) -> LayerAvailability {
        LayerSourceRules.decide(folder: folder, folderExists: folderExists, documentExists: documentExists, document: doc,
                                fileExists: { files.contains($0) }, recordingSize: size)
    }

    func testNoFolderMeansNoRow() {
        // Spec: editor-layers R1.1
        XCTAssertEqual(decide(nil, folderExists: false, documentExists: false), .none)
    }

    func testGoodLayersAreUsable() {
        // Spec: editor-layers R1.2
        let found = decide(document())
        XCTAssertEqual(found.source?.screen, folder.appendingPathComponent("screen.mp4"))
        XCTAssertEqual(found.source?.camera, folder.appendingPathComponent("camera.mov"))
        XCTAssertNil(found.source?.mask)
        let split = decide(document(mask: "mask.mp4"))
        XCTAssertEqual(split.source?.mask, folder.appendingPathComponent("mask.mp4"))
    }

    func testEveryFailureIsOneLineAndNeverUsable() {
        // Spec: editor-layers R1.3
        XCTAssertEqual(decide(nil), .unavailable(LayerSourceRules.unreadableLine))
        XCTAssertEqual(decide(nil, documentExists: false), .unavailable(LayerSourceRules.unreadableLine))
        XCTAssertEqual(decide(document(version: 2)), .unavailable(LayerSourceRules.versionLine))
        XCTAssertEqual(decide(document(screen: "failed")), .unavailable(LayerSourceRules.incompleteLine))
        XCTAssertEqual(decide(document(camera: "off")), .unavailable(LayerSourceRules.incompleteLine))
        XCTAssertEqual(decide(document(), files: ["screen.mp4"]), .unavailable(LayerSourceRules.missingLine))
        XCTAssertEqual(decide(document(mask: "mask.mp4"), files: ["screen.mp4", "camera.mp4"]), .unavailable(LayerSourceRules.missingLine))
        XCTAssertEqual(decide(document(), size: CGSize(width: 1280, height: 720)), .unavailable(LayerSourceRules.mismatchLine))
        XCTAssertNotNil(decide(document(), size: nil).source, "a size not known yet is not a mismatch")
        for line in [LayerSourceRules.unreadableLine, LayerSourceRules.versionLine, LayerSourceRules.missingLine,
                     LayerSourceRules.incompleteLine, LayerSourceRules.mismatchLine] {
            XCTAssertFalse(line.contains("\u{2014}"), "no em dashes")
            XCTAssertFalse(line.lowercased().contains("class"))
        }
    }
}
