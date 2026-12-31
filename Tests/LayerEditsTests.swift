import CoreGraphics
import XCTest

/// The timed edits of the one engine (docs/specs/editor-layers.md R10 to R17, "One engine"): the model, keyframes, the set as a
/// value, the file (inside the take's arrangement). What they do to a layout is `TakeEditRulesTests`. No codec, no picture.
final class LayerEditsTests: XCTestCase {
    private let canvas = CGSize(width: 1920, height: 1080)
    private let box = NormRect(x: 0.715, y: 0.513, width: 0.24, height: 0.427)

    // MARK: Normalized rects (R10.2)

    func testNormalizedRectMathToTheCanvas() {
        // Spec: editor-layers R10.2
        let r = NormRect(x: 0.5, y: 0.25, width: 0.25, height: 0.5)
        XCTAssertEqual(r.rect(in: canvas), CGRect(x: 960, y: 270, width: 480, height: 540))
        XCTAssertEqual(NormRect(CGRect(x: 960, y: 270, width: 480, height: 540), in: canvas), r)
    }

    // MARK: When an edit is active (R10.3)

    func testStartIsInEndIsOutAndDisabledIsNever() {
        // Spec: editor-layers R10.3
        var e = LayerEdit.hideCamera(start: 2, end: 4)
        XCTAssertFalse(e.isActive(at: 1.999))
        XCTAssertTrue(e.isActive(at: 2))
        XCTAssertTrue(e.isActive(at: 3.999))
        XCTAssertFalse(e.isActive(at: 4))
        e.enabled = false
        XCTAssertFalse(e.isActive(at: 3))
        XCTAssertFalse(LayerEdit.hideCamera(start: 5, end: 5).isActive(at: 5))
    }

    // MARK: Keyframes (R10.4)

    func testKeyframesHoldBeforeAndAfterAndBlendBetween() {
        // Spec: editor-layers R10.4
        let a = NormRect(x: 0, y: 0, width: 0.2, height: 0.2), b = NormRect(x: 0.4, y: 0.2, width: 0.4, height: 0.4)
        let e = LayerEdit.placement([RectKeyframe(t: 2, rect: a), RectKeyframe(t: 4, rect: b)], start: 0, end: 10, ease: .linear)
        XCTAssertEqual(e.rect(at: 0), a)
        XCTAssertEqual(e.rect(at: 2), a)
        let mid = try! XCTUnwrap(e.rect(at: 3))
        assertClose([mid.x, mid.y, mid.width, mid.height], [0.2, 0.1, 0.3, 0.3], accuracy: 1e-9)
        XCTAssertEqual(e.rect(at: 4), b)
        XCTAssertEqual(e.rect(at: 9), b)
    }

    func testEaseInOutIsSlowAtTheEndsAndMeetsAtTheMiddle() {
        // Spec: editor-layers R10.4
        let a = NormRect(x: 0, y: 0, width: 0.2, height: 0.2), b = NormRect(x: 1, y: 0, width: 0.2, height: 0.2)
        let e = LayerEdit.placement([RectKeyframe(t: 0, rect: a), RectKeyframe(t: 4, rect: b)], start: 0, end: 4)
        XCTAssertEqual(e.rect(at: 1)!.x, 0.15625, accuracy: 1e-9)   // smoothstep(0.25)
        XCTAssertEqual(e.rect(at: 2)!.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(e.rect(at: 3)!.x, 0.84375, accuracy: 1e-9)
    }

    func testKeyframesInAnyOrderAndNoneAndOne() {
        // Spec: editor-layers R10.4
        let a = NormRect(x: 0, y: 0, width: 0.2, height: 0.2), b = NormRect(x: 0.4, y: 0, width: 0.2, height: 0.2)
        let e = LayerEdit.placement([RectKeyframe(t: 4, rect: b), RectKeyframe(t: 2, rect: a)], start: 0, end: 10, ease: .linear)
        XCTAssertEqual(e.rect(at: 3)!.x, 0.2, accuracy: 1e-9)
        XCTAssertNil(LayerEdit.placement([], start: 0, end: 1).rect(at: 0.5))
        XCTAssertEqual(LayerEdit.placement(a, start: 0, end: 5).rect(at: 3), a)
    }

    // MARK: Which camera a move is for

    func testAPlacementMovesCamera1UnlessItNamesCamera2() {
        // Spec: editor-layers R10.1 (one engine)
        XCTAssertEqual(LayerEdit.placement(box, start: 0, end: 1).target, .camera1)
        XCTAssertNil(LayerEdit.placement(box, start: 0, end: 1).piece, "camera 1 is the default and is not written")
        XCTAssertEqual(LayerEdit.placement(box, start: 0, end: 1, piece: .camera2).target, .camera2)
    }

    // MARK: Screen zoom (R13.5)

    func testZoomKeepsTheScreensShapeAndStaysInside() {
        // Spec: editor-layers R13.5
        XCTAssertEqual(LayerEditMath.zoomRect(NormRect(x: 0.5, y: 0.7, width: 0.5, height: 0.1)),
                       NormRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        let pushed = LayerEditMath.zoomRect(NormRect(x: 0.9, y: 0.9, width: 0.4, height: 0.4))
        XCTAssertEqual(pushed.x, 0.6, accuracy: 1e-9)
        XCTAssertEqual(pushed.y, 0.6, accuracy: 1e-9)
        XCTAssertEqual(pushed.height, 0.4, "pushed back inside")
        XCTAssertEqual(LayerEditMath.zoomRect(NormRect(x: 0, y: 0, width: 5, height: 5)), NormRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(LayerEditMath.zoomRect(NormRect(x: 0, y: 0, width: 0.01, height: 0.01)).width, 0.1)
    }

    func testTheZoomControlsSetFactorAndCentre() {
        // Spec: editor-layers R13.5
        var e = LayerEdit.zoom([RectKeyframe(t: 1, rect: NormRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))], start: 1, end: 5)
        e.setZoom(factor: 4)
        XCTAssertEqual(e.rect(at: 1)?.width ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(e.rect(at: 1)?.midX ?? 0, 0.5, accuracy: 1e-9, "the centre is kept")
        e.setZoom(centreX: 0.9)
        XCTAssertEqual(e.rect(at: 1)?.x ?? 0, 0.75, accuracy: 1e-9, "pushed back inside the screen")
        e.setZoom(factor: 0.2)
        XCTAssertEqual(e.rect(at: 1)?.width ?? 0, 1, accuracy: 1e-9, "no zoom out")
    }

    private func assertClose(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, file: file, line: line)
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
    }

    // MARK: The model (R10.1)

    func testTheSetIsAValueWithUndoFriendlyEdits() {
        // Spec: editor-layers R10.1
        var set = LayerEditSet()
        let before = set
        let e = LayerEdit.hideCamera(start: 1, end: 2)
        set.add(e)
        XCTAssertNotEqual(set, before)
        var moved = e
        moved.end = 3
        set.update(moved)
        XCTAssertEqual(set.edit(id: e.id)?.end, 3)
        set.setEnabled(false, id: e.id)
        XCTAssertEqual(set.active(at: 1.5), [])
        set = before
        XCTAssertTrue(set.isEmpty, "the older value is the undo")
        set.add(e); set.remove(id: e.id)
        XCTAssertTrue(set.isEmpty)
    }

    func testBringToFrontMakesAnEditLast() {
        // Spec: editor-layers R11.2
        let a = LayerEdit.hideCamera(start: 0, end: 1), b = LayerEdit.hideCamera(start: 0, end: 1)
        var set = LayerEditSet(edits: [a, b])
        set.bringToFront(id: a.id)
        XCTAssertEqual(set.edits.map(\.id), [b.id, a.id])
    }

    // MARK: The file (inside the arrangement)

    private var everyKind: LayerEditSet {
        var set = LayerEditSet()
        set.add(.placement([RectKeyframe(t: 1, rect: box), RectKeyframe(t: 3, rect: NormRect(x: 0.04, y: 0.07, width: 0.34, height: 0.6))],
                           start: 1, end: 4, piece: .camera2))
        set.add(.blur(NormRect(x: 0.03, y: 0.04, width: 0.5, height: 0.22), strength: 0.7, style: .pixelate, start: 2, end: 10))
        set.add(.hideCamera(start: 17, end: 19))
        var zoom = LayerEdit.zoom([RectKeyframe(t: 21, rect: NormRect(x: 0.1, y: 0.05, width: 0.5, height: 0.5))], start: 21, end: 24)
        zoom.enabled = false
        set.add(zoom)
        var track = FollowTrack(seedT: 25, seed: FollowBox(x: 0.4, y: 0.2, w: 0.14, h: 0.6), sourceW: 1920, sourceH: 1080, aspect: 1.5, outputWidth: 400)
        track.keys = [FollowKey(t: 25, x: 0.2, y: 0.1, w: 0.5, h: 0.5)]
        track.done = true
        set.add(.followPerson(track, start: 25, end: 30))
        return set
    }

    func testTheEditsRideInTheArrangementAndRoundTrip() throws {
        // Spec: editor-layers R17.1 (one document with the arrangement)
        var arrangement = TakeArrangement()
        arrangement.edits = everyKind
        // The changes of a scene's boxes (studio-recording R148.10, R148.11).
        arrangement.edits.add(.placement(NormRect(x: 0, y: 0, width: 0.5, height: 0.5), start: 0, end: 1, piece: .activeSpeaker))
        arrangement.edits = SceneBoxEdits.hide(true, .everyone, at: 1, scope: .fromHere, set: arrangement.edits, takeEnd: 30).set
        arrangement.edits = SceneBoxEdits.show("you", in: .sharer, at: 1, scope: .fromHere, set: arrangement.edits, takeEnd: 30).set
        arrangement.edits = SceneBoxEdits.leaveOut(["person.2"], at: 1, scope: .fromHere, set: arrangement.edits, takeEnd: 30).set
        arrangement.look = "Blur"
        XCTAssertFalse(arrangement.isEmpty)
        let data = try JSONEncoder().encode(arrangement)
        let back = try XCTUnwrap(TakeArrangementStore.decode(data))
        XCTAssertEqual(back, arrangement)
        XCTAssertEqual(Set(back.edits.edits.map(\.kind)), Set(LayerEditKind.allCases))
    }

    func testAnEditsOnlyArrangementIsNotEmptyAndAnEmptyOneIsNoFile() throws {
        // Spec: editor-layers R17.1
        var arrangement = TakeArrangement()
        XCTAssertTrue(arrangement.isEmpty)
        arrangement.edits.add(.hideCamera(start: 1, end: 2))
        XCTAssertFalse(arrangement.isEmpty, "watching composes once any edit exists")
        let take = FileManager.default.temporaryDirectory.appendingPathComponent("edits-\(UUID().uuidString)/Take.mp4")
        try FileManager.default.createDirectory(at: take.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: take.deletingLastPathComponent()) }
        XCTAssertTrue(TakeArrangementStore.save(arrangement, for: take))
        XCTAssertEqual(TakeArrangementStore.load(for: take), arrangement)
        XCTAssertTrue(TakeArrangementStore.save(TakeArrangement(), for: take))
        XCTAssertFalse(TakeArrangementStore.exists(for: take))
    }

    func testAnArrangementFileFromBeforeTheEditsStillReads() throws {
        // Spec: editor-layers R17.2: the file has no `edits` key.
        let data = Data(#"{"version":1,"boxes":{"camera1":{"x":10,"y":20,"width":300,"height":200}},"look":"Blur"}"#.utf8)
        let a = try XCTUnwrap(TakeArrangementStore.decode(data))
        XCTAssertEqual(a.look, "Blur")
        XCTAssertEqual(a.edits.edits.count, 1, "the old whole-take box is now a key at 0")
        XCTAssertNotNil(a.rect(for: .camera1))
    }

    func testAnEditOfAKindThisVersionDoesNotKnowIsLeftOutAndTheRestStay() throws {
        // Spec: editor-layers R17.3: the first engine's shape and background edits, or a newer kind, decode to nothing.
        let good = LayerEdit.hideCamera(start: 1, end: 2)
        var json = try XCTUnwrap(String(data: try JSONEncoder().encode(LayerEditSet(edits: [good])), encoding: .utf8))
        json = json.replacingOccurrences(of: "\"edits\":[", with:
            "\"edits\":[{\"id\":\"\(UUID().uuidString)\",\"kind\":\"cameraShape\",\"start\":0,\"end\":1,\"enabled\":true,\"shape\":\"circle\"},")
        let set = try JSONDecoder().decode(LayerEditSet.self, from: Data(json.utf8))
        XCTAssertEqual(set.edits, [good])
    }

    func testMissingOptionalFieldsTakeTheirDefaults() throws {
        // Spec: editor-layers R17.2: a newer writer may leave a field out.
        let id = UUID()
        let data = Data(#"{"id":"\#(id.uuidString)","kind":"blurRegion","start":1,"end":2,"region":{"x":0,"y":0,"width":0.5,"height":0.5}}"#.utf8)
        let e = try JSONDecoder().decode(LayerEdit.self, from: data)
        XCTAssertTrue(e.enabled)
        XCTAssertEqual(e.style, .blur)
        XCTAssertEqual(e.strength, 0.6)
        XCTAssertEqual(e.target, .camera1)
    }
}
