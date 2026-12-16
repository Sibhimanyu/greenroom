import CoreGraphics
import XCTest

// Spec: editor-layers "Layers are free". Every layer (the screen, each camera) is placed anywhere, resized from a corner,
// shaped and stacked by a person; nothing changes by itself; the Stage's layouts apply to the take's own sources.
final class LayerEditRulesTests: XCTestCase {

    // MARK: Helpers

    private func box(_ role: String, _ sources: [String], _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                     radius: Double = 0) -> ProgramLayoutSnapshot.Box {
        .init(role: role, sources: sources, rect: LayerRect(x: x, y: y, width: w, height: h), radius: radius, border: false, fit: "fill", nameChip: false)
    }
    private var screen: ProgramLayoutSnapshot.Box { box("share", ["ownerScreen"], 0, 0, 1920, 1080) }
    private var cam1: ProgramLayoutSnapshot.Box { box("mainCamera", ["camera1"], 1500, 780, 380, 214, radius: 0.2) }
    private var cam2: ProgramLayoutSnapshot.Box { box("secondCamera", ["camera2"], 1100, 780, 380, 214, radius: 0.2) }
    private func snap(_ boxes: [ProgramLayoutSnapshot.Box], shape: String = "rounded") -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot(shot: "Record", cameraShape: shape, chatOn: false, reactionsOn: false, boxes: boxes)
    }
    private func resolved(_ base: ProgramLayoutSnapshot, _ edits: [LayerEdit], at t: Double = 1) -> ProgramLayoutSnapshot {
        var a = TakeArrangement()
        for e in edits { a.edits.add(e) }
        return TakeEditRules.resolve(base, arrangement: a, at: t).layout
    }
    private func plan(masks: Set<ComposePiece> = [], needs: [TakeLayerKind] = [.screen, .camera1, .camera2]) -> TakeComposePlan {
        TakeComposePlan(needs: needs, entries: [], movable: [.camera1, .camera2], maskedCameras: [], maskAvailable: masks)
    }

    // MARK: Nothing changes by itself

    func testARecordedCutoutStaysACutoutWhereverTheCameraIsMoved() {
        // Recorded over the screen as a cutout; moved off it, onto the margin: still a cutout, never rounded by position.
        let base = snap([screen, cam1], shape: "cutout")
        XCTAssertEqual(LayerEditRules.recordedShape(at: 1, in: base), .cutout)
        let moved = resolved(base, [.placement(NormRect(x: 0.01, y: 0.01, width: 0.2, height: 0.2), start: 0, end: 10)])
        XCTAssertEqual(moved.boxes[1].shape, "cutout")
        // And a camera recorded rounded stays rounded when dragged over the screen.
        let rounded = resolved(snap([screen, cam1]), [.placement(NormRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), start: 0, end: 10)])
        XCTAssertEqual(rounded.boxes[1].shape, "rounded")
    }

    func testTheScreenAndAFlushBoxAreRectanglesByDefault() {
        let base = LayerEditRules.withRecordedShapes(snap([screen, cam1]))
        XCTAssertEqual(base.boxes[0].shape, "rectangle")
        XCTAssertEqual(base.boxes[1].shape, "rounded")
    }

    // MARK: Every layer moves, shapes and stacks, keyframed

    func testTheScreenMovesLikeACamera() {
        let r = NormRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        let out = resolved(snap([screen, cam1]), [.placement(r, start: 0, end: 10, piece: .screen)])
        XCTAssertEqual(out.boxes[0].rect, LayerRect(x: 192, y: 108, width: 960, height: 540))
        XCTAssertEqual(out.boxes[1].rect, cam1.rect, "the camera is where it was")
    }

    func testAChosenShapeLastsUntilTheLayersNextChange() {
        let base = snap([screen, cam1])
        let r = NormRect(x: 0.7, y: 0.7, width: 0.2, height: 0.2)
        var edits = LayerEditSet()
        edits = CameraChanges.styling(.camera1, shape: "circle", rect: r, at: 2, scope: .fromHere, from: r, in: edits, takeEnd: 10).set
        edits = CameraChanges.styling(.camera1, shape: "rectangle", rect: r, at: 6, scope: .fromHere, from: r, in: edits, takeEnd: 10).set
        var a = TakeArrangement(); a.edits = edits
        func shape(_ t: Double) -> String? { TakeEditRules.resolve(base, arrangement: a, at: t).layout.boxes[1].shape }
        XCTAssertEqual(shape(1), "rounded", "before the first change: as recorded")
        XCTAssertEqual(shape(3), "circle")
        XCTAssertEqual(shape(7), "rectangle")
    }

    func testAMoveAfterAShapeKeepsTheShapeAndTheStack() {
        let r = NormRect(x: 0.7, y: 0.7, width: 0.2, height: 0.2)
        var edits = CameraChanges.styling(.camera1, shape: "circle", stack: -3, rect: r, at: 1, scope: .fromHere, from: r, in: LayerEditSet(), takeEnd: 10).set
        edits = CameraChanges.moving(.camera1, to: NormRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2), at: 5, scope: .fromHere, from: r, in: edits, takeEnd: 10).set
        let later = CameraChanges.inForce(at: 6, in: edits, piece: .camera1)
        XCTAssertEqual(later?.shape, "circle")
        XCTAssertEqual(later?.stack, -3)
    }

    func testWholeTakeShapeIsOneKeyAtZeroAndReplacesTheOthers() {
        let r = NormRect(x: 0.7, y: 0.7, width: 0.2, height: 0.2)
        var edits = CameraChanges.styling(.camera1, shape: "circle", rect: r, at: 4, scope: .fromHere, from: r, in: LayerEditSet(), takeEnd: 10).set
        edits = CameraChanges.styling(.camera1, shape: "rectangle", rect: r, at: 5, scope: .wholeTake, from: r, in: edits, takeEnd: 10).set
        XCTAssertEqual(edits.edits.filter { $0.target == .camera1 }.count, 1)
        XCTAssertEqual(edits.edits.first?.start, 0)
        XCTAssertEqual(edits.edits.first?.shape, "rectangle")
    }

    func testBringToFrontAndSendToBackReorderTheBoxes() {
        let base = snap([screen, cam1, cam2])
        let stacks = LayerEditRules.stacks(in: base, explicit: [:])
        XCTAssertEqual(stacks, [.screen: 0, .camera1: 1, .camera2: 2])
        let back = LayerEditRules.stack(of: .camera2, toFront: false, among: stacks)
        let out = resolved(base, [.placement([RectKeyframe(t: 0, rect: NormRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2))], start: 0, end: 10,
                                              piece: .camera2, stack: back)])
        XCTAssertEqual(out.boxes.map(\.role), ["secondCamera", "share", "mainCamera"], "behind the screen now")
        let front = LayerEditRules.stack(of: .screen, toFront: true, among: stacks)
        XCTAssertEqual(front, 3)
        let top = resolved(base, [.placement([RectKeyframe(t: 0, rect: NormRect(x: 0, y: 0, width: 1, height: 1))], start: 0, end: 10,
                                             piece: .screen, stack: front)])
        XCTAssertEqual(top.boxes.last?.role, "share")
    }

    func testCutoutIsOnlyOfferedToACameraWithAMask() {
        XCTAssertEqual(LayerEditRules.allowedShapes(.camera1, plan: plan(masks: [.camera1])), [.rectangle, .rounded, .circle, .cutout])
        XCTAssertEqual(LayerEditRules.allowedShapes(.camera2, plan: plan(masks: [.camera1])), [.rectangle, .rounded, .circle])
        XCTAssertEqual(LayerEditRules.allowedShapes(.screen, plan: plan(masks: [.camera1, .camera2])), [.rectangle, .rounded, .circle])
    }

    func testOldEditsStillDecodeAndSaveRoundTrips() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"cameraPlacement","start":0,"end":5,"keyframes":[]}"#
        let e = try JSONDecoder().decode(LayerEdit.self, from: Data(old.utf8))
        XCTAssertNil(e.shape); XCTAssertNil(e.stack)
        let made = LayerEdit.placement([RectKeyframe(t: 0, rect: NormRect(x: 0, y: 0, width: 0.5, height: 0.5))], start: 0, end: 5, piece: .screen, shape: "circle", stack: 4)
        let back = try JSONDecoder().decode(LayerEdit.self, from: try JSONEncoder().encode(made))
        XCTAssertEqual(back, made)
        XCTAssertEqual(back.target, .screen)
    }

    // MARK: Moving, resizing, snapping (viewer points)

    private let canvas = CGRect(x: 0, y: 0, width: 800, height: 450)

    func testAMoveFarFromEveryLineDoesNotSnapAndStaysOnTheCanvas() {
        let r = CGRect(x: 100, y: 100, width: 160, height: 90)
        let out = LayerEditRules.Drag.moved(r, by: CGSize(width: 37, height: 23), canvas: canvas, others: [])
        XCTAssertEqual(out.rect.origin, CGPoint(x: 137, y: 123))
        XCTAssertTrue(out.guides.isEmpty)
        let off = LayerEditRules.Drag.moved(r, by: CGSize(width: 5000, height: -5000), canvas: canvas, others: [])
        XCTAssertEqual(off.rect, CGRect(x: 640, y: 0, width: 160, height: 90))
    }

    func testAMoveSnapsOnlyWithinAFewPointsAndDrawsTheGuide() {
        let r = CGRect(x: 100, y: 100, width: 160, height: 90)
        // The left edge 4 points from the canvas edge: pulled to 0 with a vertical guide at 0.
        let near = LayerEditRules.Drag.moved(r, by: CGSize(width: -96, height: 0), canvas: canvas, others: [])
        XCTAssertEqual(near.rect.minX, 0)
        XCTAssertTrue(near.guides.contains(SnapGuide(vertical: true, position: 0)))
        // 12 points away: free.
        let far = LayerEditRules.Drag.moved(r, by: CGSize(width: -88, height: 0), canvas: canvas, others: [])
        XCTAssertEqual(far.rect.minX, 12)
        XCTAssertTrue(far.guides.isEmpty)
        // Centre to the canvas centre.
        let centre = LayerEditRules.Drag.moved(r, by: CGSize(width: 222, height: 0), canvas: canvas, others: [])
        XCTAssertEqual(centre.rect.midX, 400)
        XCTAssertTrue(centre.guides.contains(SnapGuide(vertical: true, position: 400)))
    }

    func testAMoveSnapsToAnotherLayersEdge() {
        let other = CGRect(x: 300, y: 50, width: 200, height: 120)
        let r = CGRect(x: 100, y: 300, width: 160, height: 90)
        let out = LayerEditRules.Drag.moved(r, by: CGSize(width: 245, height: 0), canvas: canvas, others: [other])   // left at 345
        XCTAssertTrue(out.guides.contains { $0.vertical && ($0.position == 300 || $0.position == 400 || $0.position == 500) })
        let to = out.rect
        XCTAssertTrue([300, 400, 500].contains(where: { abs(to.minX - $0) < 0.001 || abs(to.midX - $0) < 0.001 || abs(to.maxX - $0) < 0.001 }))
    }

    func testSnappingOffMeansNoSnap() {
        let r = CGRect(x: 100, y: 100, width: 160, height: 90)
        let out = LayerEditRules.Drag.moved(r, by: CGSize(width: -96, height: 0), canvas: canvas, others: [], snapping: false)
        XCTAssertEqual(out.rect.minX, 4)
        XCTAssertTrue(out.guides.isEmpty)
    }

    func testACornerResizeKeepsTheShapeAndTheOppositeCorner() {
        let r = CGRect(x: 100, y: 100, width: 160, height: 90)
        let out = LayerEditRules.Drag.resized(r, corner: .bottomRight, by: CGSize(width: 80, height: 0), aspect: 160.0 / 90, canvas: canvas, others: [],
                                              minWidth: 48, snapping: false)
        XCTAssertEqual(out.rect.origin, CGPoint(x: 100, y: 100), "the opposite corner stays")
        XCTAssertEqual(out.rect.width / out.rect.height, 160.0 / 90, accuracy: 1e-9)
        XCTAssertEqual(out.rect.width, 240, accuracy: 1e-9)
        let tl = LayerEditRules.Drag.resized(r, corner: .topLeft, by: CGSize(width: -40, height: -22.5), aspect: 160.0 / 90, canvas: canvas, others: [],
                                             minWidth: 48, snapping: false)
        XCTAssertEqual(tl.rect.maxX, 260, accuracy: 1e-9); XCTAssertEqual(tl.rect.maxY, 190, accuracy: 1e-9)
        XCTAssertEqual(tl.rect.width, 200, accuracy: 1e-9)
    }

    func testAResizeNeverGoesBelowTheMinimumOrPastTheCanvas() {
        let r = CGRect(x: 100, y: 100, width: 160, height: 90)
        let small = LayerEditRules.Drag.resized(r, corner: .bottomRight, by: CGSize(width: -500, height: -500), aspect: 160.0 / 90, canvas: canvas,
                                                others: [], minWidth: 48, snapping: false)
        XCTAssertEqual(small.rect.width, 48, accuracy: 1e-9)
        let big = LayerEditRules.Drag.resized(r, corner: .bottomRight, by: CGSize(width: 5000, height: 5000), aspect: 160.0 / 90, canvas: canvas,
                                              others: [], minWidth: 48, snapping: false)
        XCTAssertLessThanOrEqual(big.rect.maxX, canvas.maxX + 1e-9); XCTAssertLessThanOrEqual(big.rect.maxY, canvas.maxY + 1e-9)
    }

    func testAResizeSnapsTheMovingEdgeToTheCanvasEdge() {
        let r = CGRect(x: 100, y: 20, width: 160, height: 90)
        let out = LayerEditRules.Drag.resized(r, corner: .bottomRight, by: CGSize(width: 536, height: 0), aspect: 160.0 / 90, canvas: canvas, others: [],
                                              minWidth: 48)   // right edge would be 796: pulled to 800
        XCTAssertEqual(out.rect.maxX, 800, accuracy: 1e-9)
        XCTAssertTrue(out.guides.contains(SnapGuide(vertical: true, position: 800)))
    }

    func testNudgeIsOnePixelAndTenWithShiftAndStaysOnTheCanvas() {
        let r = NormRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2)
        let one = LayerEditRules.Nudge.moved(r, dx: 1, dy: 0, big: false)
        XCTAssertEqual(one.x - r.x, 1.0 / 1920, accuracy: 1e-12)
        let ten = LayerEditRules.Nudge.moved(r, dx: 0, dy: -1, big: true)
        XCTAssertEqual(r.y - ten.y, 10.0 / 1080, accuracy: 1e-12)
        let edge = LayerEditRules.Nudge.moved(NormRect(x: 0.8, y: 0, width: 0.2, height: 0.2), dx: 1, dy: -1, big: true)
        XCTAssertEqual(edge.x, 0.8, accuracy: 1e-12); XCTAssertEqual(edge.y, 0, accuracy: 1e-12)
    }

    // MARK: Layout cards for the take's own sources

    func testTheCardsAreTheStageConsolesForTheTakesSources() {
        let two = plan(needs: [.screen, .camera1, .camera2])
        XCTAssertEqual(LayerEditRules.cards(of: two, chosen: nil).map(\.title),
                       StageLayoutRules.cards(.init(screen: true, cameras: ["a", "b"]), chosen: nil, overrides: .init()).map(\.title))
        XCTAssertEqual(LayerEditRules.cards(of: plan(needs: [.screen, .camera1]), chosen: nil).map(\.title).prefix(3), ["Corner camera", "Side by side", "Camera large"])
        XCTAssertEqual(LayerEditRules.cards(of: plan(needs: [.camera1, .camera2]), chosen: nil).map(\.title).prefix(2), ["Side by side", "Main + corner"])
        XCTAssertEqual(LayerEditRules.cards(of: plan(needs: [.screen]), chosen: nil).map(\.title), ["Full screen"])
    }

    func testAScreenAndOneCameraCardIsRecordsOwnGeometry() {
        let p = plan(needs: [.screen, .camera1])
        let record = RecordLayoutRules.presets(RecordCombo(twoCameras: false, screen: true))
        for preset in record {
            let placed = LayerEditRules.placements(layoutID: preset.id, plan: p)
            let screenRect = placed.first { $0.piece == .screen }?.rect
            XCTAssertEqual(screenRect.map { UnitRect(x: $0.x, y: $0.y, w: $0.width, h: $0.height) }, preset.rects[.screen]?.clampedForTest)
            XCTAssertEqual(Set(placed.map(\.piece)), [.screen, .camera1])
        }
    }

    func testApplyingACardPlacesEveryLayerAndOrdersThem() {
        let p = plan(needs: [.screen, .camera1, .camera2])
        let id = StageLayoutRules.presets(LayerEditRules.sources(of: p)).first!.id
        let placements = LayerEditRules.placements(layoutID: id, plan: p)
        XCTAssertEqual(placements.count, 3)
        XCTAssertEqual(placements.map(\.stack), [0, 1, 2])
        let set = LayerEditRules.applying(placements, at: 4, scope: .fromHere, current: [:], in: LayerEditSet(), takeEnd: 10)
        for placement in placements {
            let change = CameraChanges.inForce(at: 5, in: set, piece: placement.piece)
            XCTAssertEqual(change?.stack, placement.stack)
            XCTAssertNotNil(change)
        }
        // Whole take: one key at 0 per layer.
        let whole = LayerEditRules.applying(placements, at: 4, scope: .wholeTake, current: [:], in: LayerEditSet(), takeEnd: 10)
        XCTAssertEqual(whole.edits.filter { $0.start == 0 }.count, 3)
    }

    func testACameraOnlySlotOrderFollowsTheTakesCameras() {
        let p = plan(needs: [.camera2])   // only Camera 2 was recorded: it is the take's first camera
        let placed = LayerEditRules.placements(layoutID: "fullCamera", plan: p)
        XCTAssertEqual(placed.map(\.piece), [.camera2])
    }
}

private extension UnitRect {
    /// The rect as `TakeComposeRules.clampedNorm` leaves it.
    var clampedForTest: UnitRect {
        let n = TakeComposeRules.clampedNorm(NormRect(x: x, y: y, width: w, height: h))
        return UnitRect(x: n.x, y: n.y, w: n.width, h: n.height)
    }
}
