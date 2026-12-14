import CoreGraphics
import XCTest

// Spec: editor-layers "One engine": a take from before the layout timeline (one camera, `layers.json` scenes, chat burned in) is
// read through the adapter into the same model, so the one engine edits it. Also the integration on small synthetic takes
// written to a temp folder (no layer media, no window): `TakeFolder.read` gives the same capabilities and source for both.
final class LegacyLayerAdapterTests: XCTestCase {
    private let canvas = CGSize(width: 1920, height: 1080)

    // MARK: Fixtures

    private func scene(showsContent: Bool = true, showsCamera: Bool = true, shape: String = "circle", background: String = "Normal",
                       alpha: String = "none", content: LayerRect? = LayerRect(x: 0, y: 0, width: 1920, height: 1080),
                       camera: LayerRect? = LayerRect(x: 1400, y: 560, width: 460, height: 460)) -> LayerScene {
        LayerScene(shape: shape, cameraShape: shape,
                   presenceBox: LayerPresenceBox(widthFraction: 0.24, rightInset: 0.02, bottomInset: 0.02, cutoutHeightFraction: 0.5, cutoutRightInset: 0.02),
                   showsContent: showsContent, showsCamera: showsCamera, mirrorsCamera: false, contentIsWholeDisplay: true, removal: "automatic",
                   background: background, backgroundImage: background == "Image" ? "forest" : "", liveSlot: 0, fade: nil,
                   contentRect: content, cameraRect: camera, plateRect: LayerRect(x: 0, y: 0, width: 1920, height: 1080),
                   screenSourceSize: LayerSize(width: 1920, height: 1080), cameraSourceSize: LayerSize(width: 1280, height: 720),
                   cameraSourceRect: nil, whiteboardMode: false, marksPresent: false, alpha: alpha)
    }

    private func document(_ scenes: [(Double, LayerScene)], camera: Bool = true, screen: Bool = true, alpha: Bool = true) -> LayerDocument {
        var timeline = LayerTimeline()
        for (t, s) in scenes { _ = timeline.observe(s, at: t) }
        var doc = LayerDocument(take: "Old.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        if screen { doc.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hevc", status: "ok") }
        if camera { doc.tracks.camera = LayerTrackInfo(file: "camera.mov", codec: "hevcWithAlpha", alpha: alpha, status: "ok") }
        doc.events = timeline.events
        return doc
    }

    // MARK: The timeline

    func testEachSceneBecomesALayoutSnapshotWithTheBoxesTheStageDrew() throws {
        let doc = document([(0, scene()), (5, scene(showsCamera: false)), (9, scene(showsContent: false, camera: nil))])
        let t = try XCTUnwrap(LegacyLayerAdapter.timeline(from: doc))
        XCTAssertFalse(t.overlaysBurnedIn, "the adapted timeline has nothing to draw over the picture")
        XCTAssertEqual(t.entries.map(\.t), [0, 5, 9])
        let first = try XCTUnwrap(t.layout(at: 1))
        XCTAssertEqual(first.boxes.map(\.role), ["share", "mainCamera"])
        XCTAssertEqual(first.boxes[0].sources, ["ownerScreen"])
        XCTAssertEqual(first.boxes[1].sources, ["camera1"])
        XCTAssertEqual(first.boxes[1].rect, LayerRect(x: 1400, y: 560, width: 460, height: 460), "the camera where the stage drew it")
        XCTAssertEqual(try XCTUnwrap(t.layout(at: 6)).boxes.map(\.role), ["share"], "camera off: no camera box")
        let me = try XCTUnwrap(t.layout(at: 10))
        XCTAssertEqual(me.boxes.map(\.role), ["mainCamera"], "no screen: the camera fills the picture")
        XCTAssertEqual(me.boxes[0].rect, LayerRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    func testTheLookAndTheShapeAreCarried() throws {
        let doc = document([(0, scene(shape: "cutout", background: "Blur", alpha: "backgroundEffect")), (4, scene(shape: "roundedRectangle"))])
        let t = try XCTUnwrap(LegacyLayerAdapter.timeline(from: doc))
        XCTAssertEqual(t.layout(at: 1)?.cameraShape, "cutout")
        XCTAssertEqual(t.layout(at: 1)?.look, "Blur")
        XCTAssertEqual(t.layout(at: 5)?.cameraShape, "rounded", "Rounded rectangle and Square draw as the rounded box")
        XCTAssertNil(t.layout(at: 5)?.look)
        XCTAssertEqual(LegacyLayerAdapter.snapshot(of: scene(background: "Image", alpha: "backgroundEffect"), canvas: canvas).lookImage, "forest")
    }

    func testNoDocumentOrNoSceneIsNoTimeline() {
        XCTAssertNil(LegacyLayerAdapter.timeline(from: nil))
        XCTAssertNil(LegacyLayerAdapter.timeline(from: document([])))
    }

    // MARK: Capabilities

    private func manifest(_ doc: LayerDocument) -> TakeLayerManifest { TakeLayerManifest(document: doc, fileExists: { _ in true }) }

    func testAnOldTakeComposesWithItsChatStillBurnedIn() throws {
        let doc = document([(0, scene()), (5, scene(shape: "cutout", alpha: "cutout"))])
        let (c, adapted) = LegacyLayerAdapter.capabilities(manifest: manifest(doc), document: doc, layout: nil)
        XCTAssertNotNil(adapted)
        let plan = try XCTUnwrap(c.availability.plan)
        XCTAssertEqual(plan.needs, [.screen, .camera1])
        XCTAssertEqual(plan.movable, [.camera1])
        XCTAssertTrue(TakeEditRules.canHideCamera(plan))
        XCTAssertTrue(c.overlaysBurnedIn, "the flat copy of an old take has its chat in it")
        XCTAssertFalse(c.hasLayoutTimeline)
        XCTAssertTrue(TakeEditRules.defaultsOn(c))
        XCTAssertTrue(plan.maskedCameras.contains(.camera1), "the cutout scene had its mask")
    }

    func testATakeWithALayoutTimelineIsReadAsItIs() {
        let doc = document([(0, scene())])
        let layout = ProgramLayoutTimeline()
        let (c, adapted) = LegacyLayerAdapter.capabilities(manifest: manifest(doc), document: doc, layout: layout)
        XCTAssertNil(adapted)
        XCTAssertEqual(c, TakeCapabilities.decide(manifest: manifest(doc), timeline: layout))
    }

    func testATakeWithNoLayersAtAllIsStillNothingToCompose() {
        let (c, adapted) = LegacyLayerAdapter.capabilities(manifest: TakeLayerManifest(document: nil, fileExists: { _ in true }), document: nil, layout: nil)
        XCTAssertNil(adapted)
        XCTAssertEqual(c.availability, .notProgram)
        XCTAssertEqual(TakeEditRules.unavailableLine(c), LayerWords.noLayersLine)
    }

    // MARK: On disk (a small synthetic layered take in a temp folder)

    private func makeTake(layout: Bool, doc: LayerDocument) throws -> (take: URL, cleanup: () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("one-engine-\(UUID().uuidString)", isDirectory: true)
        let take = dir.appendingPathComponent("Take.mp4")
        let layers = LayerStore.folder(for: take)
        try FileManager.default.createDirectory(at: layers, withIntermediateDirectories: true)
        for name in ["screen.mp4", "camera.mov"] { try Data("x".utf8).write(to: layers.appendingPathComponent(name)) }
        XCTAssertTrue(LayerStore.writeFinal(doc, in: layers))
        if layout {
            let t = ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [ProgramLayoutEntry(t: 0, layout: ProgramLayoutSnapshot(
                shot: "Record", cameraShape: "rounded", chatOn: false, reactionsOn: false, boxes: [
                    .init(role: "share", sources: ["ownerScreen"], rect: LayerRect(x: 0, y: 0, width: 1920, height: 1080), radius: 0, border: false, fit: "fit", nameChip: false),
                    .init(role: "mainCamera", sources: ["camera1"], rect: LayerRect(x: 1500, y: 780, width: 380, height: 214), radius: 0, border: false, fit: "fill", nameChip: false)]))])
            ProgramLayoutStore.finish(t, for: take)
        }
        return (take, { try? FileManager.default.removeItem(at: dir) })
    }

    func testTheSameReadGivesANewTakeAndAnOldTakeTheSameModel() throws {
        let doc = document([(0, scene())])
        let new = try makeTake(layout: true, doc: doc); defer { new.cleanup() }
        let old = try makeTake(layout: false, doc: doc); defer { old.cleanup() }
        let a = TakeFolder.read(new.take), b = TakeFolder.read(old.take)
        for contents in [a, b] {
            XCTAssertNotNil(contents.composeSource, "one engine: both can be composed")
            XCTAssertEqual(contents.capabilities.availability.plan?.needs, [.screen, .camera1])
            XCTAssertTrue(TakeEditRules.defaultsOn(contents.capabilities))
            XCTAssertEqual(contents.composeSource?.files.map(\.key), ["screen", "camera1"])
        }
        XCTAssertFalse(a.capabilities.overlaysBurnedIn)
        XCTAssertTrue(b.capabilities.overlaysBurnedIn, "an old take's chat is in its flat copy")
        XCTAssertNil(b.layout, "the file on disk is not invented: the adapted timeline lives in the compose source")
        XCTAssertNotNil(b.composeSource?.timeline.layout(at: 1))
    }

    func testEditsSavedWithTheArrangementComeBackWithTheTake() throws {
        let new = try makeTake(layout: true, doc: document([(0, scene())])); defer { new.cleanup() }
        var arrangement = TakeArrangement()
        arrangement.edits.add(.hideCamera(start: 1, end: 3))
        arrangement.edits.add(.blur(NormRect(x: 0, y: 0, width: 0.3, height: 0.3), start: 2, end: 4))
        XCTAssertTrue(TakeFolder.saveArrangement(arrangement, for: new.take))
        XCTAssertTrue(TakeFolder.hasArrangement(new.take), "watching composes once an edit exists")
        let read = TakeFolder.read(new.take)
        XCTAssertEqual(read.arrangement, arrangement)
        XCTAssertEqual(TakeComposeRules.watchSource(availability: read.capabilities.availability, arrangement: read.arrangement), .composed)
        // The engine reads what was saved: at 2.5 s the camera is gone and the screen is blurred in its region.
        let source = try XCTUnwrap(read.composeSource)
        let frame = try XCTUnwrap(TakeEditRules.frame(at: 2.5, timeline: source.timeline, arrangement: read.arrangement))
        XCTAssertEqual(frame.layout.boxes.map(\.role), ["share"])
        XCTAssertEqual(frame.screen.blurs.count, 1)
        XCTAssertTrue(TakeFolder.saveArrangement(TakeArrangement(), for: new.take))
        XCTAssertFalse(TakeFolder.hasArrangement(new.take))
    }
}
