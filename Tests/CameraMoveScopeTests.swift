import XCTest

// Spec: studio-recording R64.3; edit-audit P5 / step 3. A camera move applies to a stretch: from the playhead on until the next
// move of that camera. "For the whole take" is a choice (a key at 0). A move at 0:10 never changes 0:03.
final class CameraMoveScopeTests: XCTestCase {

    private func box(_ role: String, _ sources: [String], _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> ProgramLayoutSnapshot.Box {
        .init(role: role, sources: sources, rect: LayerRect(x: x, y: y, width: w, height: h), radius: 0, border: false, fit: "fill", nameChip: false)
    }
    private func snap(_ boxes: [ProgramLayoutSnapshot.Box]) -> ProgramLayoutSnapshot {
        ProgramLayoutSnapshot(shot: "Record", cameraShape: "rounded", chatOn: false, reactionsOn: false, boxes: boxes)
    }
    /// The audit's take: Camera 1 fills the frame for the first 5 s, then screen + a corner camera.
    private var opening: ProgramLayoutSnapshot { snap([box("mainCamera", ["camera1"], 0, 0, 1920, 1080)]) }
    private var corner: ProgramLayoutSnapshot {
        snap([box("share", ["ownerScreen"], 0, 0, 1920, 1080), box("mainCamera", ["camera1"], 1500, 780, 380, 214)])
    }
    private var timeline: ProgramLayoutTimeline {
        ProgramLayoutTimeline(overlaysBurnedIn: false, entries: [ProgramLayoutEntry(t: 0, layout: opening), ProgramLayoutEntry(t: 5, layout: corner)])
    }
    private let takeEnd = 60.0
    private let topLeft = NormRect(x: 0.02, y: 0.03, width: 0.2, height: 0.2)

    private func cam(_ piece: ComposePiece = .camera1, at t: Double, _ a: TakeArrangement) -> LayerRect? {
        TakeEditRules.frame(at: t, timeline: timeline, arrangement: a)?.layout.boxes
            .first { TakeComposeRules.piece(of: $0) == piece }?.rect
    }
    private func arrangement(_ set: LayerEditSet) -> TakeArrangement { var a = TakeArrangement(); a.edits = set; return a }

    func testADragAtTenSecondsDoesNotChangeThreeSeconds() {
        let before = cam(at: 3, TakeArrangement())
        XCTAssertEqual(before, LayerRect(x: 0, y: 0, width: 1920, height: 1080), "camera full frame as recorded")
        let moved = CameraChanges.moving(.camera1, to: topLeft, at: 10, scope: .fromHere, from: topLeft, in: LayerEditSet(), takeEnd: takeEnd)
        let a = arrangement(moved.set)
        XCTAssertEqual(cam(at: 3, a), before, "0:03 is untouched")
        XCTAssertEqual(cam(at: 9.99, a), LayerRect(x: 1500, y: 780, width: 380, height: 214), "still as recorded just before")
        let at10 = try? XCTUnwrap(cam(at: 10, a))
        XCTAssertEqual(at10?.x ?? -1, 0.02 * 1920, accuracy: 1e-6)
        XCTAssertEqual(at10?.y ?? -1, 0.03 * 1080, accuracy: 1e-6)
        XCTAssertEqual(cam(at: 59, a)?.x ?? -1, 0.02 * 1920, accuracy: 1e-6, "and it stays until the next move")
    }

    func testAMoveLastsUntilTheNextMoveOfThatCamera() {
        var set = CameraChanges.moving(.camera1, to: topLeft, at: 10, scope: .fromHere, from: topLeft, in: LayerEditSet(), takeEnd: takeEnd).set
        let right = NormRect(x: 0.7, y: 0.5, width: 0.2, height: 0.2)
        set = CameraChanges.moving(.camera1, to: right, at: 30, scope: .fromHere, from: topLeft, in: set, takeEnd: takeEnd).set
        let a = arrangement(set)
        XCTAssertEqual(cam(at: 20, a)?.x ?? -1, 0.02 * 1920, accuracy: 1e-6)
        XCTAssertEqual(cam(at: 30, a)?.x ?? -1, 0.7 * 1920, accuracy: 1e-6)
        XCTAssertEqual(cam(at: 3, a), LayerRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    func testForTheWholeTakeIsOneKeyAtZeroAndReplacesTheOtherMovesOfThatCamera() {
        var set = CameraChanges.moving(.camera1, to: topLeft, at: 10, scope: .fromHere, from: topLeft, in: LayerEditSet(), takeEnd: takeEnd).set
        let hide = LayerEdit.hideCamera(start: 40, end: 45)
        set.add(hide)
        let whole = CameraChanges.moving(.camera1, to: topLeft, at: 25, scope: .wholeTake, from: topLeft, in: set, takeEnd: takeEnd)
        let placements = whole.set.edits.filter(CameraChanges.isChange)
        XCTAssertEqual(placements.count, 1)
        XCTAssertEqual(placements[0].start, 0)
        XCTAssertEqual(placements[0].end, takeEnd)
        XCTAssertEqual(placements[0].keyframes.count, 1, "a whole-take move is one key at 0")
        XCTAssertTrue(whole.set.edits.contains(hide), "other kinds of edit stay")
        let a = arrangement(whole.set)
        for t in [0.0, 3, 9, 30, 59] { XCTAssertEqual(cam(at: t, a)?.x ?? -1, 0.02 * 1920, accuracy: 1e-6, "at \(t)") }
    }

    func testTheWholeTakeMoveKeepsItsDiamondWhenMovedAgain() {
        let first = CameraChanges.moving(.camera1, to: topLeft, at: 4, scope: .wholeTake, from: topLeft, in: LayerEditSet(), takeEnd: takeEnd)
        let second = CameraChanges.moving(.camera1, to: NormRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2), at: 9, scope: .wholeTake,
                                          from: topLeft, in: first.set, takeEnd: takeEnd)
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(CameraChanges.changes(in: second.set).count, 1)
    }

    func testTwoCamerasKeepTheirOwnMoves() {
        let two = snap([box("share", ["ownerScreen"], 0, 0, 1920, 1080), box("mainCamera", ["camera1"], 1500, 780, 380, 214),
                        box("secondCamera", ["camera2"], 1100, 780, 380, 214)])
        var set = CameraChanges.moving(.camera2, to: topLeft, at: 0, scope: .wholeTake, from: topLeft, in: LayerEditSet(), takeEnd: takeEnd).set
        set = CameraChanges.moving(.camera1, to: NormRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2), at: 10, scope: .fromHere,
                                   from: topLeft, in: set, takeEnd: takeEnd).set
        let late = TakeEditRules.resolve(two, arrangement: arrangement(set), at: 20).layout
        XCTAssertEqual(late.boxes.first { TakeComposeRules.piece(of: $0) == .camera2 }?.rect.x ?? -1, 0.02 * 1920, accuracy: 1e-6,
                       "camera 2's whole-take move was not ended by camera 1's move")
        XCTAssertEqual(late.boxes.first { TakeComposeRules.piece(of: $0) == .camera1 }?.rect.x ?? -1, 0.5 * 1920, accuracy: 1e-6)
        XCTAssertEqual(CameraChanges.changes(in: set).map(\.piece).sorted { $0.rawValue < $1.rawValue }, [.camera1, .camera2])
    }

    func testAnOldWholeTakeBoxReadsAsAKeyAtZeroToTheEnd() throws {
        // A file written before camera moves were keyframes.
        let data = Data(#"{"version":1,"boxes":{"camera1":{"x":96,"y":54,"width":384,"height":216}},"look":"Blur","edits":{"version":1,"edits":[]}}"#.utf8)
        let a = try XCTUnwrap(TakeArrangementStore.decode(data))
        XCTAssertEqual(a.look, "Blur")
        let moves = CameraChanges.changes(in: a.edits)
        XCTAssertEqual(moves.count, 1)
        XCTAssertEqual(moves[0].time, 0)
        XCTAssertEqual(moves[0].piece, .camera1)
        XCTAssertGreaterThanOrEqual(moves[0].end, takeEnd, "to the end of the take")
        for t in [0.0, 3, 50] { XCTAssertEqual(cam(at: t, a)?.x ?? -1, 96, accuracy: 1e-6) }
        // Saved again, the old key is gone and nothing changes.
        let again = try XCTUnwrap(TakeArrangementStore.decode(try JSONEncoder().encode(a)))
        XCTAssertEqual(again, a)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(a), as: UTF8.self).contains("boxes"))
    }

    func testAMoveFromHereAfterAMigratedWholeTakeBoxEndsTheOldOneThere() throws {
        let data = Data(#"{"version":1,"boxes":{"camera1":{"x":96,"y":54,"width":384,"height":216}}}"#.utf8)
        let old = try XCTUnwrap(TakeArrangementStore.decode(data))
        let set = CameraChanges.moving(.camera1, to: topLeft, at: 10, scope: .fromHere, from: topLeft, in: old.edits, takeEnd: takeEnd).set
        let a = arrangement(set)
        XCTAssertEqual(cam(at: 3, a)?.x ?? -1, 96, accuracy: 1e-6, "0:03 keeps the old whole-take place")
        XCTAssertEqual(cam(at: 12, a)?.x ?? -1, 0.02 * 1920, accuracy: 1e-6)
    }
}
