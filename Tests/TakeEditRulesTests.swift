import CoreGraphics
import CoreImage
import XCTest

// Spec: editor-layers "One engine"; studio-recording R64.3. The timed edits over the recorded layout, where a blur lands on the
// screen, what a take allows (one truth from its capabilities) and the old-take adapter.
final class TakeEditRulesTests: XCTestCase {

    // MARK: Helpers

    private func box(_ role: String, _ sources: [String], _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> ProgramLayoutSnapshot.Box {
        .init(role: role, sources: sources, rect: LayerRect(x: x, y: y, width: w, height: h), radius: 0, border: false, fit: "fill", nameChip: false)
    }
    private var screenBox: ProgramLayoutSnapshot.Box { box("share", ["ownerScreen"], 0, 0, 1920, 1080) }
    private var cam1: ProgramLayoutSnapshot.Box { box("mainCamera", ["camera1"], 1500, 780, 380, 214) }
    private var cam2: ProgramLayoutSnapshot.Box { box("secondCamera", ["camera2"], 1100, 780, 380, 214) }
    private func snap(_ boxes: [ProgramLayoutSnapshot.Box]) -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot(shot: "Record", cameraShape: "rounded", chatOn: false, reactionsOn: false, boxes: boxes)
    }
    private func arrangement(_ edits: [LayerEdit], boxes: [ComposePiece: LayerRect] = [:]) -> TakeArrangement {
        var a = TakeArrangement()
        for (piece, rect) in boxes { a.set(rect, for: piece) }   // a whole-take move first: timed moves win over it
        for edit in edits { a.edits.add(edit) }
        return a
    }
    private func rect(of piece: ComposePiece, in s: ProgramLayoutSnapshot) -> LayerRect? {
        s.boxes.first { TakeComposeRules.piece(of: $0) == piece }?.rect
    }
    private let corner = NormRect(x: 0.04, y: 0.07, width: 0.2, height: 0.2)

    // MARK: No edits

    func testAWholeTakeMoveIsAKeyAtZeroThatMovesOnlyThatCamera() {
        let base = snap([screenBox, cam1, cam2])
        let a = arrangement([], boxes: [.camera1: LayerRect(x: 10, y: 20, width: 400, height: 225)])
        let out = TakeEditRules.resolve(base, arrangement: a, at: 3)
        XCTAssertEqual(rect(of: .camera1, in: out.layout), LayerRect(x: 10, y: 20, width: 400, height: 225))
        XCTAssertEqual(rect(of: .camera2, in: out.layout), rect(of: .camera2, in: base))
        XCTAssertEqual(out.layout.boxes.first?.rect, base.boxes.first?.rect)
        XCTAssertTrue(out.screen.isEmpty)
        XCTAssertEqual(TakeEditRules.resolve(base, arrangement: TakeArrangement(), at: 3).layout, LayerEditRules.withRecordedShapes(base), "no edits: as recorded, with each layer's recorded shape written on it")
    }

    // MARK: Hide the camera for a stretch

    func testHidingTheCameraDropsOnlyCameraBoxesForTheStretch() {
        let base = snap([screenBox, cam1, cam2])
        let a = arrangement([.hideCamera(start: 2, end: 4)])
        XCTAssertEqual(TakeEditRules.resolve(base, arrangement: a, at: 1.99).layout.boxes.count, 3)
        let hidden = TakeEditRules.resolve(base, arrangement: a, at: 2).layout
        XCTAssertEqual(hidden.boxes.map(\.role), ["share"], "the screen fills the picture; both cameras are gone")
        XCTAssertEqual(TakeEditRules.resolve(base, arrangement: a, at: 3.99).layout.boxes.count, 1)
        XCTAssertEqual(TakeEditRules.resolve(base, arrangement: a, at: 4).layout.boxes.count, 3, "the end is out")
    }

    func testADisabledHideDoesNothingAndMeDrawsACameraSoItGoes() {
        var off = LayerEdit.hideCamera(start: 0, end: 10)
        off.enabled = false
        XCTAssertEqual(TakeEditRules.resolve(snap([screenBox, cam1]), arrangement: arrangement([off]), at: 5).layout.boxes.count, 2)
        let me = box("myScreen", ["ownerCamera"], 0, 0, 1920, 1080)
        XCTAssertTrue(TakeEditRules.drawsCamera(me))
        XCTAssertTrue(TakeEditRules.resolve(snap([me]), arrangement: arrangement([.hideCamera(start: 0, end: 10)]), at: 5).layout.boxes.isEmpty)
        XCTAssertFalse(TakeEditRules.drawsCamera(screenBox))
    }

    // MARK: Move the camera, with keyframes

    func testATimedMoveFollowsItsKeyframesForThatCameraOnly() {
        let a = NormRect(x: 0, y: 0, width: 0.2, height: 0.2), b = NormRect(x: 0.4, y: 0.2, width: 0.2, height: 0.2)
        let move = LayerEdit.placement([RectKeyframe(t: 2, rect: a), RectKeyframe(t: 4, rect: b)], start: 2, end: 6, ease: .linear)
        let base = snap([screenBox, cam1, cam2])
        let mid = TakeEditRules.resolve(base, arrangement: arrangement([move]), at: 3).layout
        let r = rect(of: .camera1, in: mid)!
        XCTAssertEqual(r.x, 0.2 * 1920, accuracy: 1e-6)
        XCTAssertEqual(r.y, 0.1 * 1080, accuracy: 1e-6)
        XCTAssertEqual(rect(of: .camera2, in: mid), rect(of: .camera2, in: base), "camera 2 is not moved")
        XCTAssertEqual(rect(of: .camera1, in: TakeEditRules.resolve(base, arrangement: arrangement([move]), at: 1).layout),
                       rect(of: .camera1, in: base), "before the stretch: as recorded")
        XCTAssertEqual(rect(of: .camera1, in: TakeEditRules.resolve(base, arrangement: arrangement([move]), at: 6).layout),
                       rect(of: .camera1, in: base), "after the stretch: as recorded")
    }

    func testAMoveOfCamera2NamesItAndATimedMoveBeatsTheWholeTakeBox() {
        let base = snap([screenBox, cam1, cam2])
        let move2 = LayerEdit.placement(corner, start: 0, end: 5, piece: .camera2)
        XCTAssertEqual(rect(of: .camera2, in: TakeEditRules.resolve(base, arrangement: arrangement([move2]), at: 1).layout)?.x ?? 0,
                       0.04 * 1920, accuracy: 1e-6)
        let whole = LayerRect(x: 100, y: 100, width: 400, height: 225)
        let a = arrangement([.placement(corner, start: 2, end: 4)], boxes: [.camera1: whole])
        XCTAssertEqual(rect(of: .camera1, in: TakeEditRules.resolve(base, arrangement: a, at: 1).layout), whole, "whole-take box outside the stretch")
        XCTAssertEqual(rect(of: .camera1, in: TakeEditRules.resolve(base, arrangement: a, at: 3).layout)?.x ?? 0, 0.04 * 1920, accuracy: 1e-6)
    }

    func testALaterMoveOfTheSameCameraWinsWhereTheyOverlap() {
        let first = LayerEdit.placement(NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), start: 0, end: 10)
        let second = LayerEdit.placement(NormRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2), start: 4, end: 6)
        let a = arrangement([first, second])
        let base = snap([screenBox, cam1])
        XCTAssertEqual(rect(of: .camera1, in: TakeEditRules.resolve(base, arrangement: a, at: 2).layout)?.x ?? 0, 0.1 * 1920, accuracy: 1e-6)
        XCTAssertEqual(rect(of: .camera1, in: TakeEditRules.resolve(base, arrangement: a, at: 5).layout)?.x ?? 0, 0.5 * 1920, accuracy: 1e-6)
    }

    func testHidingBeatsAMoveOnTheSameStretch() {
        let a = arrangement([.placement(corner, start: 0, end: 10), .hideCamera(start: 0, end: 10)])
        XCTAssertEqual(TakeEditRules.resolve(snap([screenBox, cam1]), arrangement: a, at: 5).layout.boxes.map(\.role), ["share"])
    }

    // MARK: The screen's own edits never touch the camera

    func testBlursAndZoomAreForTheScreenPictureAndTheLayoutIsUntouched() {
        let region = NormRect(x: 0.03, y: 0.04, width: 0.5, height: 0.22)
        let zoom = LayerEdit.zoom([RectKeyframe(t: 0, rect: NormRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))], start: 0, end: 10)
        let a = arrangement([.blur(region, strength: 7, start: 1, end: 5), zoom])
        let base = snap([screenBox, cam1])
        let frame = TakeEditRules.resolve(base, arrangement: a, at: 2)
        XCTAssertEqual(frame.layout, LayerEditRules.withRecordedShapes(base), "a blur and a zoom change no box: the camera is drawn as it was, over the screen")
        XCTAssertEqual(frame.screen.blurs, [ScreenBlur(region: region, strength: 1, style: .blur)], "strength is clamped")
        XCTAssertEqual(frame.screen.zoom, NormRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertTrue(TakeEditRules.resolve(base, arrangement: a, at: 7).screen.blurs.isEmpty, "the blur ended")
        XCTAssertNotNil(TakeEditRules.resolve(base, arrangement: a, at: 7).screen.zoom)
    }

    func testSeveralBlursAreActiveTogetherInListOrder() {
        let r1 = NormRect(x: 0, y: 0, width: 0.2, height: 0.2), r2 = NormRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2)
        let a = arrangement([.blur(r1, start: 0, end: 5), .blur(r2, strength: 1, style: .pixelate, start: 3, end: 8)])
        let base = snap([screenBox])
        XCTAssertEqual(TakeEditRules.resolve(base, arrangement: a, at: 4).screen.blurs.map(\.region), [r1, r2])
        XCTAssertEqual(TakeEditRules.resolve(base, arrangement: a, at: 6).screen.blurs.map(\.region), [r2])
    }

    func testTheFrameFollowsTheTimelineAndHasNoneBeforeAnyLayout() {
        let t = ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [
            ProgramLayoutEntry(t: 0, layout: snap([screenBox, cam1])), ProgramLayoutEntry(t: 10, layout: snap([screenBox]))])
        let a = arrangement([.hideCamera(start: 0, end: 20)])
        XCTAssertEqual(TakeEditRules.frame(at: 5, timeline: t, arrangement: a)?.layout.boxes.count, 1)
        XCTAssertNil(TakeEditRules.frame(at: 5, timeline: ProgramLayoutTimeline(), arrangement: a))
    }

    // MARK: Where a blur lands on the screen picture

    private let canvas = CGSize(width: 1920, height: 1080)

    func testAFilledScreenMapsTheRegionThroughTheBox() {
        // A 1920x1080 screen filling the canvas: the region is the same part of the screen.
        let r = TakeEditRules.screenSourceRect(region: NormRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                                               box: CGRect(origin: .zero, size: canvas), canvas: canvas, source: canvas)
        XCTAssertEqual(r, CGRect(x: 480, y: 270, width: 960, height: 540))
        // The same screen at 2560x1440 is the same part, in its own pixels.
        let big = TakeEditRules.screenSourceRect(region: NormRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                                                 box: CGRect(origin: .zero, size: canvas), canvas: canvas, source: CGSize(width: 2560, height: 1440))
        XCTAssertEqual(big, CGRect(x: 640, y: 360, width: 1280, height: 720))
    }

    func testAScreenInASmallerBoxMapsAndClipsTheRegion() {
        let box = CGRect(x: 960, y: 0, width: 960, height: 540)       // top right quarter
        // The region covers the whole canvas: only the screen's own part comes back, all of it.
        let all = TakeEditRules.screenSourceRect(region: NormRect(x: 0, y: 0, width: 1, height: 1), box: box, canvas: canvas, source: canvas)
        XCTAssertEqual(all, CGRect(origin: .zero, size: canvas))
        // A region in the box's left half is the screen's left half.
        let left = TakeEditRules.screenSourceRect(region: NormRect(x: 0.5, y: 0, width: 0.25, height: 0.5), box: box, canvas: canvas, source: canvas)
        XCTAssertEqual(left, CGRect(x: 0, y: 0, width: 960, height: 1080))
        // A region that misses the box.
        XCTAssertNil(TakeEditRules.screenSourceRect(region: NormRect(x: 0, y: 0.6, width: 0.3, height: 0.3), box: box, canvas: canvas, source: canvas))
    }

    func testAnUprightScreenOverItsOwnBlurIsMappedOnlyWhereItIsDrawn() {
        // A 1080x1920 phone screen whole in a 16:9 box: drawn at 607.5 wide, centred (bars either side).
        let phone = CGSize(width: 1080, height: 1920)
        let bars = TakeEditRules.screenSourceRect(region: NormRect(x: 0, y: 0, width: 0.1, height: 1), box: CGRect(origin: .zero, size: canvas),
                                                  canvas: canvas, source: phone)
        XCTAssertNil(bars, "over the bars there is no screen to blur")
        let mid = try! XCTUnwrap(TakeEditRules.screenSourceRect(region: NormRect(x: 0.4, y: 0, width: 0.2, height: 1),
                                                                box: CGRect(origin: .zero, size: canvas), canvas: canvas, source: phone))
        XCTAssertEqual(mid.minY, 0, accuracy: 1e-6)
        XCTAssertEqual(mid.height, 1920, accuracy: 1e-6)
        XCTAssertGreaterThan(mid.width, 0)
    }

    // MARK: What a take allows (one truth)

    private func manifest(screen: String? = "ok", camera: String? = "ok", camera2: String? = nil) -> TakeLayerManifest {
        var doc = LayerDocument(take: "T.mp4", canvas: LayerSize(width: 1920, height: 1080), frameRate: 30, firstFramePTS: 0)
        if let screen { doc.tracks.screen = LayerTrackInfo(file: "screen.mp4", codec: "hevc", status: screen) }
        if let camera { doc.tracks.camera = LayerTrackInfo(file: "camera.mov", codec: "hevcWithAlpha", alpha: true, status: camera) }
        if let camera2 { doc.tracks.camera2 = LayerTrackInfo(file: "camera2.mov", codec: "hevcWithAlpha", alpha: true, status: camera2) }
        return TakeLayerManifest(document: doc, fileExists: { _ in true })
    }
    private func timeline(_ boxes: [ProgramLayoutSnapshot.Box]) -> ProgramLayoutTimeline {
        ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [ProgramLayoutEntry(t: 0, layout: snap(boxes))])
    }
    private func plan(_ c: TakeCapabilities) -> TakeComposePlan? { c.availability.plan }

    func testAComposableTakeIsOnByDefaultAndUsable() {
        let c = TakeCapabilities.decide(manifest: manifest(), timeline: timeline([screenBox, cam1]))
        XCTAssertTrue(TakeEditRules.defaultsOn(c))
        XCTAssertNil(TakeEditRules.unavailableLine(c))
        XCTAssertEqual(LayerAccess(c, on: true), .usable(on: true))
        XCTAssertEqual(LayerAccess(c, on: false), .usable(on: false))
        XCTAssertNil(LayerWords.timelineLine(LayerAccess(c, on: true)))
    }

    func testEveryMessageForATakeThatCannotBeEditedIsTheSameLine() {
        // The contradiction this replaces: a line under the timeline saying "no layers" while the panel offered Edit from layers,
        // H refusing in other words, and Shift-B blurring the whole picture.
        let people = box("activeSpeaker", ["person(7)"], 0, 0, 1920, 1080)
        let flat = TakeCapabilities.decide(manifest: manifest(), timeline: timeline([people, cam1]))
        let none = TakeCapabilities.decide(manifest: TakeLayerManifest(document: nil, fileExists: { _ in true }), timeline: nil)
        let failed = TakeCapabilities.decide(manifest: manifest(camera: "failed"), timeline: timeline([screenBox, cam1]))
        for c in [flat, none, failed] {
            XCTAssertFalse(TakeEditRules.defaultsOn(c))
            let line = try! XCTUnwrap(TakeEditRules.unavailableLine(c))
            let access = LayerAccess(c, on: true)
            XCTAssertEqual(access, .unavailable(line))
            XCTAssertEqual(LayerWords.timelineLine(access), line, "the line under the timeline")
            for action in [LayerPickAction.hideCamera, .blurScreen, .zoomScreen] {
                XCTAssertEqual(LayerPickRules.state(action, access: access, plan: plan(c), stretch: (1, 5)), .off(line), "H, Shift-B and the rows")
            }
            XCTAssertEqual(LayerPickRules.blurTarget(access: access), .picture, "only a flat take blurs the finished picture")
        }
        XCTAssertEqual(TakeEditRules.unavailableLine(flat), TakeComposeRules.otherPeopleLine)
        XCTAssertEqual(TakeEditRules.unavailableLine(none), LayerWords.noLayersLine)
        XCTAssertEqual(TakeEditRules.unavailableLine(failed), "Camera 1 could not be saved for editing, so this take is edited from the recording.")
    }

    func testWhatEachActionNeedsComesFromThePlan() {
        let both = plan(TakeCapabilities.decide(manifest: manifest(), timeline: timeline([screenBox, cam1])))!
        let cameraOnly = plan(TakeCapabilities.decide(manifest: manifest(screen: nil),
                                                      timeline: timeline([box("mainCamera", ["camera1"], 0, 0, 1920, 1080)])))!
        XCTAssertTrue(TakeEditRules.canHideCamera(both)); XCTAssertTrue(TakeEditRules.canBlurScreen(both))
        XCTAssertFalse(TakeEditRules.canHideCamera(cameraOnly)); XCTAssertFalse(TakeEditRules.canBlurScreen(cameraOnly))
        XCTAssertNil(TakeEditRules.hideReason(both)); XCTAssertNotNil(TakeEditRules.hideReason(cameraOnly))
        XCTAssertEqual(TakeEditRules.blurReason(cameraOnly), TakeEditRules.noScreenReason)
    }

    // MARK: Words

    func testTheWordsAreCalmAndNeverSayClass() {
        for line in [TakeEditRules.noCameraReason, TakeEditRules.noScreenForHideReason, TakeEditRules.noScreenReason,
                     LayerWords.noLayersLine, LayerWords.offLine, LayerWords.zoomNote] {
            XCTAssertFalse(line.contains("\u{2014}"))
            XCTAssertFalse(line.lowercased().contains("class"))
        }
    }

    // MARK: The screen's blur is drawn on the screen picture only

    func testABlurSoftensItsRegionAndLeavesTheRestOfTheScreenAlone() throws {
        // A hard checkerboard: sharp edges everywhere. After the blur the region's contrast drops; outside it nothing changes.
        let size = CGSize(width: 1920, height: 1080)
        let generator = try XCTUnwrap(CIFilter(name: "CICheckerboardGenerator"))
        generator.setValue(8, forKey: "inputWidth")
        generator.setValue(CIVector(x: 0, y: 0), forKey: "inputCenter")
        generator.setValue(CIColor.white, forKey: "inputColor0")
        generator.setValue(CIColor.black, forKey: "inputColor1")
        let board = try XCTUnwrap(generator.outputImage).cropped(to: CGRect(origin: .zero, size: size))
        var edits = ScreenEdits()
        edits.blurs = [ScreenBlur(region: NormRect(x: 0, y: 0, width: 0.5, height: 0.5), strength: 1, style: .blur)]
        let out = ScreenEditsDrawing.apply(edits, to: board, box: CGRect(origin: .zero, size: size), canvas: size)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        func contrast(_ image: CIImage, _ rect: CGRect) -> Double {
            var px = [UInt8](repeating: 0, count: Int(rect.width * rect.height) * 4)
            context.render(image, toBitmap: &px, rowBytes: Int(rect.width) * 4, bounds: rect, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            let grey = stride(from: 0, to: px.count, by: 4).map { Double(px[$0]) }
            return (grey.max() ?? 0) - (grey.min() ?? 0)
        }
        // Core Image rects (bottom-left): the blurred region is the screen's top left, so the top of the picture.
        let inside = CGRect(x: 100, y: 700, width: 200, height: 200)     // top-left part, away from the region's edge
        let outside = CGRect(x: 1400, y: 100, width: 200, height: 200)   // bottom right, untouched
        XCTAssertGreaterThan(contrast(board, inside), 200)
        XCTAssertLessThan(contrast(out, inside), 60, "the region is blurred")
        XCTAssertEqual(contrast(out, outside), contrast(board, outside), accuracy: 1, "the rest of the screen is as it was")
    }

    func testAZoomShowsThatPartOfTheScreenAtItsOwnShape() {
        let size = CGSize(width: 1920, height: 1080)
        let board = CIImage(color: .red).cropped(to: CGRect(origin: .zero, size: size))
        var edits = ScreenEdits()
        edits.zoom = NormRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        let out = ScreenEditsDrawing.apply(edits, to: board, box: CGRect(origin: .zero, size: size), canvas: size)
        XCTAssertEqual(out.extent.width, 960, accuracy: 1)
        XCTAssertEqual(out.extent.height, 540, accuracy: 1)
        XCTAssertEqual(out.extent.origin, .zero)
        XCTAssertEqual(ScreenEditsDrawing.apply(ScreenEdits(), to: board, box: .zero, canvas: size).extent, board.extent, "no edit: the same picture")
    }
}
