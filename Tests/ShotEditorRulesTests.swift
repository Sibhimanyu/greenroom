import XCTest

// Spec: studio-recording R33.7, the shot editor's rules (boxes, snapping, inspector, cards, the draft).
final class ShotEditorRulesTests: XCTestCase {
    private typealias R = ShotEditorRules
    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> UnitRect { UnitRect(x: x, y: y, w: w, h: h) }

    // Spec: studio-recording R33.7
    func testAddingABoxPutsItOnTopAndNeverOffTheCanvas() {
        var d = ShotDesign(name: "T")
        var ids: [String] = []
        for role in ShotRole.allCases + ShotRole.allCases {
            let r = R.adding(role, to: d)
            d = r.design; ids.append(r.boxID)
        }
        XCTAssertEqual(d.boxes.map(\.id), ids)
        for b in d.boxes {
            XCTAssertGreaterThanOrEqual(b.rect.x, 0); XCTAssertGreaterThanOrEqual(b.rect.y, 0)
            XCTAssertLessThanOrEqual(b.rect.maxX, 1 + 1e-9); XCTAssertLessThanOrEqual(b.rect.maxY, 1 + 1e-9)
        }
        XCTAssertEqual(d.boxes[0].fit, ShotRole.me.defaultFit)
        XCTAssertEqual(d.boxes[2].fit, .fill)
        XCTAssertEqual(d.boxes[ShotRole.allCases.firstIndex(of: .share)!].fit, .fit)
    }

    // Spec: studio-recording R33.7
    func testTheFirstBoxIsCentredAndLaterOnesStepAside() {
        let a = R.defaultRect(for: .me, existing: 0), b = R.defaultRect(for: .me, existing: 1)
        XCTAssertEqual(a.midX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(a.midY, 0.5, accuracy: 1e-9)
        XCTAssertNotEqual(a, b)
    }

    // Spec: studio-recording R33.7
    func testDeletingABoxAndWhatGetsSelectedNext() {
        var d = ShotDesign(name: "T", boxes: [ShotBox(id: "a", role: .me, rect: rect(0, 0, 0.3, 0.3)),
                                              ShotBox(id: "b", role: .share, rect: rect(0, 0, 0.3, 0.3)),
                                              ShotBox(id: "c", role: .chat, rect: rect(0, 0, 0.3, 0.3))])
        XCTAssertEqual(R.selectionAfterRemoving("b", from: d), "a")
        XCTAssertEqual(R.selectionAfterRemoving("a", from: d), "b")
        d = R.removing("b", from: d)
        XCTAssertEqual(d.boxes.map(\.id), ["a", "c"])
        XCTAssertNil(R.selectionAfterRemoving("a", from: ShotDesign(name: "T", boxes: [d.boxes[0]])))
    }

    // Spec: studio-recording R33.7
    func testBringForwardAndSendBackMoveOneStepAndTheEndsStop() {
        let d = ShotDesign(name: "T", boxes: ["a", "b", "c"].map { ShotBox(id: $0, role: .me, rect: rect(0, 0, 0.3, 0.3)) })
        XCTAssertEqual(R.reordering("a", .forward, in: d).boxes.map(\.id), ["b", "a", "c"])
        XCTAssertEqual(R.reordering("c", .back, in: d).boxes.map(\.id), ["a", "c", "b"])
        XCTAssertEqual(R.reordering("a", .toFront, in: d).boxes.map(\.id), ["b", "c", "a"])
        XCTAssertEqual(R.reordering("c", .toBack, in: d).boxes.map(\.id), ["c", "a", "b"])
        XCTAssertFalse(R.canMove(.forward, "c", in: d))
        XCTAssertFalse(R.canMove(.back, "a", in: d))
        XCTAssertEqual(R.reordering("c", .forward, in: d), d)
        XCTAssertFalse(R.canMove(.forward, "zzz", in: d))
    }

    // Spec: studio-recording R33.7
    func testAMoveSnapsToTheCanvasCentreAndEdges() {
        let box = rect(0.1, 0.1, 0.2, 0.2)
        let centre = R.snapMove(box, toOrigin: CGPoint(x: 0.397, y: 0.2), neighbours: [], threshold: 0.01)
        XCTAssertEqual(centre.rect.midX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(centre.guidesX, [0.5])
        XCTAssertEqual(centre.rect.y, 0.2, accuracy: 1e-9, "free on the other axis")
        XCTAssertTrue(centre.guidesY.isEmpty)
        let edge = R.snapMove(box, toOrigin: CGPoint(x: 0.005, y: 0.2), neighbours: [], threshold: 0.01)
        XCTAssertEqual(edge.rect.x, 0)
        let right = R.snapMove(box, toOrigin: CGPoint(x: 0.797, y: 0.2), neighbours: [], threshold: 0.01)
        XCTAssertEqual(right.rect.maxX, 1, accuracy: 1e-9)
    }

    // Spec: studio-recording R33.7
    func testAMoveSnapsToAnotherBoxsEdgesAndCentre() {
        let other = rect(0.5, 0.5, 0.3, 0.3)
        let toEdge = R.snapMove(rect(0, 0, 0.2, 0.2), toOrigin: CGPoint(x: 0.296, y: 0.1), neighbours: [other], threshold: 0.01)
        XCTAssertEqual(toEdge.rect.maxX, 0.5, accuracy: 1e-9, "its right edge meets the other's left")
        let toCentre = R.snapMove(rect(0, 0, 0.2, 0.2), toOrigin: CGPoint(x: 0.1, y: 0.546), neighbours: [other], threshold: 0.01)
        XCTAssertEqual(toCentre.rect.midY, 0.65, accuracy: 1e-9)
    }

    // Spec: studio-recording R33.7
    func testAMoveFarFromEverythingIsFreeAndStaysOnTheCanvas() {
        let free = R.snapMove(rect(0, 0, 0.2, 0.2), toOrigin: CGPoint(x: 0.123, y: 0.234), neighbours: [], threshold: 0.005)
        XCTAssertEqual(free.rect.x, 0.123, accuracy: 1e-9)
        XCTAssertEqual(free.rect.y, 0.234, accuracy: 1e-9)
        let off = R.snapMove(rect(0, 0, 0.2, 0.2), toOrigin: CGPoint(x: 3, y: -2), neighbours: [], threshold: 0.005)
        XCTAssertEqual(off.rect.maxX, 1, accuracy: 1e-9)
        XCTAssertEqual(off.rect.y, 0)
    }

    // Spec: studio-recording R33.7
    func testAResizeSnapsTheMovingEdgeAndHoldsTheMinimum() {
        let start = rect(0.2, 0.2, 0.3, 0.3)
        let snapped = R.snapResize(start, handle: .right, delta: CGPoint(x: 0.296, y: 0), neighbours: [], threshold: 0.01)
        XCTAssertEqual(snapped.rect.maxX, 0.796, accuracy: 1e-9, "nothing near: free")
        XCTAssertEqual(snapped.rect.x, 0.2, accuracy: 1e-9, "the other edge holds")
        let toCentre = R.snapResize(start, handle: .right, delta: CGPoint(x: 0.004, y: 0), neighbours: [], threshold: 0.01)
        XCTAssertEqual(toCentre.rect.maxX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(toCentre.guidesX, [0.5])
        let tiny = R.snapResize(start, handle: .bottomRight, delta: CGPoint(x: -0.9, y: -0.9), neighbours: [], threshold: 0.001)
        XCTAssertEqual(tiny.rect.w, ShotBox.minimum, accuracy: 1e-9)
        XCTAssertEqual(tiny.rect.h, ShotBox.minimum, accuracy: 1e-9)
        let corner = R.snapResize(start, handle: .topLeft, delta: CGPoint(x: -0.9, y: -0.9), neighbours: [], threshold: 0.001)
        XCTAssertEqual(corner.rect.x, 0)
        XCTAssertEqual(corner.rect.y, 0)
        XCTAssertEqual(corner.rect.maxX, 0.5, accuracy: 1e-9)
    }

    // Spec: studio-recording R33.7
    func testArrowNudgeStaysOnTheCanvas() {
        XCTAssertEqual(R.nudged(rect(0.9, 0.5, 0.1, 0.1), dx: 1, dy: 0, big: false).x, 0.9, accuracy: 1e-9)
        XCTAssertEqual(R.nudged(rect(0.5, 0.5, 0.1, 0.1), dx: 1, dy: -1, big: true).x, 0.7, accuracy: 1e-9)
        XCTAssertEqual(R.nudged(rect(0.5, 0.5, 0.1, 0.1), dx: 0, dy: -1, big: false).y, 0.48, accuracy: 1e-9)
    }

    // Spec: studio-recording R33.7
    func testTheInspectorShowsOnlyWhatARoleHas() {
        XCTAssertFalse(R.showsLook(.chat)); XCTAssertFalse(R.showsLook(.reactions)); XCTAssertTrue(R.showsLook(.share))
        XCTAssertFalse(R.showsFit(.everyoneGrid)); XCTAssertTrue(R.showsFit(.activeSpeaker)); XCTAssertFalse(R.showsFit(.chat))
        XCTAssertTrue(R.showsNameChip(.sharer)); XCTAssertTrue(R.showsNameChip(.everyoneGrid))
        XCTAssertFalse(R.showsNameChip(.share)); XCTAssertFalse(R.showsNameChip(.myScreen)); XCTAssertFalse(R.showsNameChip(.chat))
        XCTAssertTrue(R.showsColours(ShotBackground()))
        XCTAssertFalse(R.showsColours(ShotBackground(kind: .blurOfShare, colour: .ink)), "the swatches fold away, never grey")
        XCTAssertEqual(R.roundingPercent(0.456), 46)
        XCTAssertEqual(R.roundingPercent(9), 100)
    }

    // Spec: studio-recording R33.5
    func testACardSaysWhenItsShotIsLiveOrEdited() {
        var lib = ShotLibrary()
        XCTAssertEqual(R.caption("myStage", library: lib, live: .myStage), "Live on the recording")
        XCTAssertNil(R.caption("everyone", library: lib, live: .myStage))
        var e = ShotBuiltIns.design("everyone")!; e.name = "All"
        lib.save(e)
        XCTAssertEqual(R.caption("everyone", library: lib, live: .myStage), "Edited")
        XCTAssertEqual(R.caption("everyone", library: lib, live: .design(e)), "Live on the recording")
    }

    // Spec: studio-recording R33.3
    func testTheKeyLineFollowsTheBuiltInsThenSavedOrder() {
        var lib = ShotLibrary()
        lib.save(ShotDesign(id: "custom-a", name: "A", boxes: [ShotBox(role: .me, rect: rect(0, 0, 0.5, 0.5))]))
        XCTAssertTrue(R.keyLine(for: "everyone", library: lib).hasPrefix("Key 2"))
        XCTAssertTrue(R.keyLine(for: "custom-a", library: lib).hasPrefix("Key 8"), "R41.4: after the seven built-ins")
        XCTAssertEqual(R.keyLine(for: "custom-zzz", library: lib), "Appears in the Studio panel once saved")
        for i in 0..<8 { lib.save(ShotDesign(id: "custom-\(i)", name: "N\(i)", boxes: [ShotBox(role: .me, rect: rect(0, 0, 0.5, 0.5))])) }
        XCTAssertTrue(R.keyLine(for: "custom-7", library: lib).hasPrefix("Click only"))
    }

    // Spec: studio-recording R33 (trivial states)
    func testADraftIsSavableOnlyWithABoxAndAChange() {
        let blank = ShotDesign(name: "New scene")
        XCTAssertFalse(R.Session(new: blank).canSave, "no box: Save is off")
        var withBox = blank; withBox.boxes = [ShotBox(role: .me, rect: rect(0, 0, 0.5, 0.5))]
        XCTAssertTrue(R.Session(new: withBox).canSave)
        var s = R.Session(editing: withBox)
        XCTAssertFalse(s.isDirty); XCTAssertFalse(s.canSave)
        s.draft.name = "Renamed"
        XCTAssertTrue(s.isDirty); XCTAssertTrue(s.canSave)
        s.draft.boxes = []
        XCTAssertFalse(s.canSave)
    }

    // Spec: studio-recording R33 (trivial states)
    func testNewShotNamesAreNeverTheSame() {
        XCTAssertEqual(R.newDraft(existingNames: []).name, "New scene")
        XCTAssertEqual(R.newDraft(existingNames: ["New scene"]).name, "New scene 2")
        XCTAssertEqual(R.newDraft(existingNames: ["New scene", "New scene 2"]).name, "New scene 3")
        XCTAssertTrue(R.newDraft(existingNames: []).id.hasPrefix("custom-"))
        XCTAssertTrue(R.newDraft(existingNames: []).boxes.isEmpty)
    }

    // Spec: studio-recording R40.1
    func testFollowTheSpeakerIsOfferedOnASecondCameraBoxOnly() {
        XCTAssertTrue(ShotEditorRules.showsFollowSpeaker(.camera2))
        XCTAssertFalse(ShotEditorRules.showsFollowSpeaker(.camera1))
        XCTAssertFalse(ShotEditorRules.showsFollowSpeaker(.activeSpeaker))
    }
}
