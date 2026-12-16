import XCTest

// Spec: studio-recording R64.3. Edit mode composes a take from its layers: which layers can be composed, the per-take
// arrangement (override), the layout at a time with it, the look and the fallbacks.
final class TakeComposeRulesTests: XCTestCase {

    // MARK: Helpers

    private func box(_ role: String, _ sources: [String], _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> ProgramLayoutSnapshot.Box {
        .init(role: role, sources: sources, rect: LayerRect(x: x, y: y, width: w, height: h), radius: 0, border: false, fit: "fill", nameChip: false)
    }
    private func snap(_ boxes: [ProgramLayoutSnapshot.Box], shape: String = "rounded", look: String? = nil) -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot(shot: "Record", cameraShape: shape, chatOn: false, reactionsOn: false, boxes: boxes, look: look)
    }
    private var screenBox: ProgramLayoutSnapshot.Box { box("share", ["ownerScreen"], 0, 0, 1920, 1080) }
    private var cam1Corner: ProgramLayoutSnapshot.Box { box("mainCamera", ["camera1"], 1500, 780, 380, 214) }
    private var cam2Corner: ProgramLayoutSnapshot.Box { box("secondCamera", ["camera2"], 1100, 780, 380, 214) }
    private func timeline(_ s: ProgramLayoutSnapshot..., burnedIn: Bool = false) -> ProgramLayoutTimeline {
        ProgramLayoutTimeline(overlaysBurnedIn: burnedIn, entries: s.enumerated().map { ProgramLayoutEntry(t: Double($0.offset) * 10, layout: $0.element) })
    }
    private func manifest(screen: String? = "ok", camera: String? = "ok", camera2: String? = nil, alpha: Bool = true) -> TakeLayerManifest {
        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        if let screen { doc.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hevc", status: screen) }
        if let camera { doc.tracks.camera = LayerTrackInfo(file: "camera.mov", codec: "hevcWithAlpha", alpha: alpha, status: camera) }
        if let camera2 { doc.tracks.camera2 = LayerTrackInfo(file: "camera2.mov", codec: "hevcWithAlpha", alpha: alpha, status: camera2) }
        return TakeLayerManifest(document: doc, fileExists: { _ in true })
    }
    private func plan(_ a: TakeComposeAvailability) -> TakeComposePlan? { if case .composable(let p) = a { return p }; return nil }
    private func line(_ a: TakeComposeAvailability) -> String? { if case .flatOnly(let l) = a { return l }; return nil }

    // MARK: Which layers can be composed

    func testNoTimelineOrBurnedInIsAnOldTakeAndSaysNothing() {
        XCTAssertEqual(TakeComposeRules.decide(manifest: manifest(), timeline: nil), .notProgram)
        let old = timeline(snap([screenBox, cam1Corner]), burnedIn: true)
        XCTAssertEqual(TakeComposeRules.decide(manifest: manifest(), timeline: old), .notProgram)
    }

    func testScreenAndOneCameraCompose() {
        let a = TakeComposeRules.decide(manifest: manifest(), timeline: timeline(snap([screenBox, cam1Corner])))
        let p = plan(a)
        XCTAssertNotNil(p)
        XCTAssertEqual(p?.needs, [.screen, .camera1])
        XCTAssertEqual(p?.movable, [.camera1])
    }

    func testTwoCamerasAreBothMovable() {
        let a = TakeComposeRules.decide(manifest: manifest(camera2: "ok"),
                                        timeline: timeline(snap([screenBox, cam1Corner, cam2Corner])))
        XCTAssertEqual(plan(a)?.movable, [.camera1, .camera2])
        XCTAssertEqual(plan(a)?.needs, [.screen, .camera1, .camera2])
    }

    func testACameraOnlyTakeNeedsNoScreen() {
        let full = box("mainCamera", ["camera1"], 0, 0, 1920, 1080)
        let a = TakeComposeRules.decide(manifest: manifest(screen: nil), timeline: timeline(snap([full])))
        XCTAssertEqual(plan(a)?.needs, [.camera1])
    }

    func testANeededLayerThatFailedFallsBackToTheFlatCopyWithOneLine() {
        let a = TakeComposeRules.decide(manifest: manifest(camera2: "failed"),
                                        timeline: timeline(snap([screenBox, cam1Corner, cam2Corner])))
        XCTAssertEqual(line(a), "Camera 2 could not be saved for editing, so this take is edited from the recording.")
    }

    func testAMissingNeededLayerFallsBack() {
        let a = TakeComposeRules.decide(manifest: manifest(camera: nil), timeline: timeline(snap([screenBox, cam1Corner])))
        XCTAssertNotNil(line(a))
    }

    func testAFailedLayerNobodyShowsDoesNotMatter() {
        // Camera 2 failed but no snapshot ever drew it.
        let a = TakeComposeRules.decide(manifest: manifest(camera2: "failed"), timeline: timeline(snap([screenBox, cam1Corner])))
        XCTAssertNotNil(plan(a))
    }

    func testOtherPeoplesPicturesAreOnlyInTheRecording() {
        let people = box("activeSpeaker", ["person(7)"], 0, 0, 1920, 1080)
        let a = TakeComposeRules.decide(manifest: manifest(), timeline: timeline(snap([people, cam1Corner])))
        XCTAssertEqual(line(a), TakeComposeRules.otherPeopleLine)
        let zoomShare = box("share", ["share"], 0, 0, 1920, 1080)
        XCTAssertEqual(line(TakeComposeRules.decide(manifest: manifest(), timeline: timeline(snap([zoomShare])))), TakeComposeRules.otherPeopleLine)
    }

    func testOverlayBoxesAreIgnored() {
        let chat = box("chat", ["stage"], 1500, 100, 400, 500)
        XCTAssertNotNil(plan(TakeComposeRules.decide(manifest: manifest(), timeline: timeline(snap([screenBox, cam1Corner, chat])))))
    }

    func testNoLayersAtAllFallsBackWithTheCalmLine() {
        let empty = TakeLayerManifest(document: nil, fileExists: { _ in true })
        XCTAssertEqual(line(TakeComposeRules.decide(manifest: empty, timeline: timeline(snap([screenBox, cam1Corner])))),
                       TakeComposeRules.noLayersLine)
    }

    func testAnOneCameraPictureWithASecondCameraTakeIsNotComposed() {
        // The "My camera" picture of a two-camera take depends on an arrangement the file does not keep.
        let mine = box("myCamera", ["ownerCamera"], 0, 0, 1920, 1080)
        let a = TakeComposeRules.decide(manifest: manifest(camera2: "ok"), timeline: timeline(snap([mine])))
        XCTAssertNotNil(line(a))
        XCTAssertNotNil(plan(TakeComposeRules.decide(manifest: manifest(), timeline: timeline(snap([mine])))))
    }

    // MARK: Masks and the look (R64.3)

    func testALookNeedsTheCameraToHaveBeenRecordedWithAMask() {
        let blur = TakeComposeRules.decide(manifest: manifest(), timeline: timeline(snap([screenBox, cam1Corner], look: "Blur")))
        XCTAssertEqual(plan(blur)?.maskedCameras, [.camera1])
        XCTAssertTrue(plan(blur)!.canChangeLook(.camera1))
        let none = TakeComposeRules.decide(manifest: manifest(), timeline: timeline(snap([screenBox, cam1Corner], look: "Normal")))
        XCTAssertEqual(plan(none)?.maskedCameras, [])
        XCTAssertFalse(plan(none)!.canChangeLook(.camera1))
    }

    func testACutoutShapeAlsoMeansAMask() {
        let a = TakeComposeRules.decide(manifest: manifest(camera2: "ok"),
                                        timeline: timeline(snap([screenBox, cam1Corner, cam2Corner], shape: "cutout")))
        XCTAssertEqual(plan(a)?.maskedCameras, [.camera1, .camera2])
    }

    func testNoMaskFileMeansNoMaskEvenWhenALookWasOn() {
        // A camera layer that is not an alpha movie and has no mask file: nothing to blur with.
        let a = TakeComposeRules.decide(manifest: manifest(alpha: false), timeline: timeline(snap([screenBox, cam1Corner], look: "Blur")))
        XCTAssertEqual(plan(a)?.maskedCameras, [])
    }

    func testTheLookIsRecordedUnlessChangedAndOnlyWithAMask() {
        XCTAssertEqual(TakeComposeRules.look(recorded: "Blur", override: nil, hasMask: true), "Blur")
        XCTAssertEqual(TakeComposeRules.look(recorded: "Blur", override: "Normal", hasMask: true), "Normal")
        XCTAssertEqual(TakeComposeRules.look(recorded: nil, override: "Image", hasMask: true), "Image")
        XCTAssertEqual(TakeComposeRules.look(recorded: "Blur", override: "Image", hasMask: false), "Normal")
        XCTAssertEqual(TakeComposeRules.look(recorded: nil, override: nil, hasMask: true), "Normal")
    }

    func testTheNoMaskLineIsOneCalmSentence() {
        XCTAssertEqual(TakeComposeRules.noMaskLine,
                       "This camera was recorded without a person cut-out, so its background cannot be changed. It can still be moved and resized.")
    }

    // MARK: The arrangement (the per-take override)

    func testTheArrangementIsCodableAndEmptyUntilSet() throws {
        var a = TakeArrangement()
        XCTAssertTrue(a.isEmpty)
        a.set(LayerRect(x: 100, y: 200, width: 300, height: 169), for: .camera2)
        a.look = "Blur"
        XCTAssertFalse(a.isEmpty)
        let back = try JSONDecoder().decode(TakeArrangement.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back, a)
        XCTAssertEqual(try XCTUnwrap(back.rect(for: .camera2)?.x), 100, accuracy: 1e-6)
        XCTAssertNil(back.rect(for: .camera1))
        a.set(nil, for: .camera2); a.look = nil
        XCTAssertTrue(a.isEmpty)
    }

    func testAnArrangementFromAnotherVersionIsIgnored() throws {
        let data = Data(#"{"version":99,"boxes":{}}"#.utf8)
        XCTAssertNil(TakeArrangementStore.decode(data))
        XCTAssertNotNil(TakeArrangementStore.decode(Data(#"{"version":1,"boxes":{}}"#.utf8)))
        XCTAssertNil(TakeArrangementStore.decode(Data("nonsense".utf8)))
    }

    func testTheArrangementIsSavedBesideTheTakeAndAnEmptyOneRemovesTheFile() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tcr-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let take = dir.appendingPathComponent("Take 1.mp4")
        XCTAssertEqual(TakeArrangementStore.url(for: take).lastPathComponent, "Take 1.arrange.json")
        XCTAssertFalse(TakeArrangementStore.exists(for: take))
        var a = TakeArrangement()
        a.set(LayerRect(x: 10, y: 20, width: 400, height: 225), for: .camera1)
        XCTAssertTrue(TakeArrangementStore.save(a, for: take))
        XCTAssertTrue(TakeArrangementStore.exists(for: take))
        XCTAssertEqual(TakeArrangementStore.load(for: take), a)
        XCTAssertTrue(TakeArrangementStore.save(TakeArrangement(), for: take))
        XCTAssertFalse(TakeArrangementStore.exists(for: take))
        XCTAssertEqual(TakeArrangementStore.load(for: take), TakeArrangement())
    }

    func testAnArrangedRectIsKeptOnTheCanvasAndNotTinier() {
        let off = TakeComposeRules.clamped(LayerRect(x: 1800, y: 1000, width: 400, height: 300))
        XCTAssertLessThanOrEqual(off.x + off.width, 1920)
        XCTAssertLessThanOrEqual(off.y + off.height, 1080)
        let tiny = TakeComposeRules.clamped(LayerRect(x: -5, y: -5, width: 3, height: 3))
        XCTAssertEqual(tiny.x, 0)
        XCTAssertGreaterThanOrEqual(tiny.width, 1920 * 0.06 - 0.001)
        XCTAssertGreaterThanOrEqual(tiny.height, 1080 * 0.06 - 0.001)
        let nan = TakeComposeRules.clamped(LayerRect(x: .nan, y: 0, width: .infinity, height: 100))
        XCTAssertTrue(nan.x.isFinite && nan.width.isFinite)
    }

    // MARK: The layout at a time, with the arrangement

    func testTheLayoutAtATimeIsTheRecordedOneWithTheArrangementLaidOver() {
        let early = snap([screenBox, cam1Corner])
        let late = snap([screenBox, box("mainCamera", ["camera1"], 20, 20, 300, 169)])
        let tl = timeline(early, late)
        var a = TakeArrangement()
        a.set(LayerRect(x: 40, y: 50, width: 500, height: 281), for: .camera1)
        for t in [0.0, 12] {
            let l = TakeComposeRules.layout(at: t, timeline: tl, arrangement: a)
            let r = l?.boxes.first(where: { $0.role == "mainCamera" })?.rect
            XCTAssertEqual(r?.x ?? 0, 40, accuracy: 1e-6); XCTAssertEqual(r?.y ?? 0, 50, accuracy: 1e-6)
            XCTAssertEqual(r?.width ?? 0, 500, accuracy: 1e-6); XCTAssertEqual(r?.height ?? 0, 281, accuracy: 1e-6)
            XCTAssertEqual(l?.boxes.first(where: { $0.role == "share" })?.rect, LayerRect(x: 0, y: 0, width: 1920, height: 1080))
        }
        // No arrangement: the recorded boxes, each at its own time.
        XCTAssertEqual(TakeComposeRules.layout(at: 0, timeline: tl, arrangement: TakeArrangement())?.boxes.last?.rect.x, 1500)
        XCTAssertEqual(TakeComposeRules.layout(at: 12, timeline: tl, arrangement: TakeArrangement())?.boxes.last?.rect.x, 20)
        XCTAssertNil(TakeComposeRules.layout(at: 0, timeline: ProgramLayoutTimeline(), arrangement: a))
    }

    func testAnArrangementForACameraNotInTheShotChangesNothing() {
        var a = TakeArrangement()
        a.set(LayerRect(x: 1, y: 2, width: 300, height: 200), for: .camera2)
        let s = snap([screenBox, cam1Corner])
        XCTAssertEqual(TakeEditRules.resolve(s, arrangement: a, at: 1).layout, LayerEditRules.withRecordedShapes(s))
    }

    func testTheArrangeItemsAreTheMovableBoxesAsFractionsOfTheCanvas() {
        let s = snap([screenBox, cam1Corner, cam2Corner])
        let items = TakeComposeRules.arrangeItems(in: s)
        XCTAssertEqual(items.map(\.piece), [.camera1, .camera2])
        XCTAssertEqual(items[0].x, 1500.0 / 1920, accuracy: 1e-9)
        XCTAssertEqual(items[0].h, 214.0 / 1080, accuracy: 1e-9)
        XCTAssertEqual(TakeComposeRules.programRect(x: 0.5, y: 0.25, w: 0.25, h: 0.5), LayerRect(x: 960, y: 270, width: 480, height: 540))
    }

    // MARK: What watching shows (R64.3)

    func testWatchingShowsTheFlatCopyUntilAnEditExists() {
        let ok = TakeComposeRules.decide(manifest: manifest(), timeline: timeline(snap([screenBox, cam1Corner])))
        XCTAssertEqual(TakeComposeRules.watchSource(availability: ok, arrangement: TakeArrangement()), .flatWithOverlays)
        var a = TakeArrangement(); a.look = "Blur"
        XCTAssertEqual(TakeComposeRules.watchSource(availability: ok, arrangement: a), .composed)
    }

    func testWatchingFallsBackToTheFlatCopyWhenTheLayersCannotBeUsed() {
        var a = TakeArrangement(); a.set(LayerRect(x: 1, y: 1, width: 300, height: 200), for: .camera1)
        XCTAssertEqual(TakeComposeRules.watchSource(availability: .flatOnly("x"), arrangement: a), .flatWithOverlays)
        XCTAssertEqual(TakeComposeRules.watchSource(availability: .notProgram, arrangement: a), .flatWithOverlays)
    }
}
