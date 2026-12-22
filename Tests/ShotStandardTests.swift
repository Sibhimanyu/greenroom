import XCTest

// Spec: studio-recording R48, only the layout of a scene is the owner's; the look is one standard.
final class ShotStandardTests: XCTestCase {
    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> UnitRect { UnitRect(x: x, y: y, w: w, h: h) }

    // Spec: studio-recording R48.3
    func testEveryBuiltInIsAlreadyStandard() {
        for d in ShotBuiltIns.all { XCTAssertTrue(ShotStandard.isStandard(d), d.name) }
    }

    // Spec: studio-recording R48.2, R48.3
    func testACustomLookIsNormalizedOnLoad() throws {
        let messy = ShotDesign(id: "custom-x", name: "Mine",
                               boxes: [ShotBox(id: "a", role: .activeSpeaker, rect: rect(0.1, 0.1, 0.5, 0.5), radius: 1, border: false, fit: .fit, nameChip: false),
                                       ShotBox(id: "b", role: .share, rect: rect(0, 0, 1, 1), radius: 0.7, border: true, fit: .fill)],
                               background: ShotBackground(kind: .blurOfShare, colour: .soft))
        // Through the settings file: encode, decode, then the library takes it in.
        let data = try JSONEncoder().encode([messy])
        let lib = ShotLibrary(saved: try JSONDecoder().decode([ShotDesign].self, from: data))
        let d = try XCTUnwrap(lib.design("custom-x"))
        XCTAssertEqual(d.background, ShotStandard.background)
        XCTAssertEqual(d.background.kind, .colour); XCTAssertEqual(d.background.colour, .ink)
        let a = try XCTUnwrap(d.boxes.first { $0.id == "a" }), b = try XCTUnwrap(d.boxes.first { $0.id == "b" })
        XCTAssertEqual(a.radius, ShotStandard.radius); XCTAssertTrue(a.border); XCTAssertEqual(a.fit, .fill); XCTAssertTrue(a.nameChip)
        XCTAssertEqual(b.radius, 0, "full-bleed is square"); XCTAssertFalse(b.border); XCTAssertEqual(b.fit, .fit)
        XCTAssertEqual(a.rect, rect(0.1, 0.1, 0.5, 0.5), "the layout is untouched")
    }

    // Spec: studio-recording R48.3
    func testSavingNormalizesToo() {
        var lib = ShotLibrary()
        lib.save(ShotDesign(id: "custom-y", name: "Y", boxes: [ShotBox(id: "a", role: .myCamera, rect: rect(0.2, 0.2, 0.3, 0.3), radius: 0.9, border: false)],
                            background: ShotBackground(kind: .blurOfShare, colour: .body)))
        XCTAssertTrue(ShotStandard.isStandard(lib.design("custom-y")!))
        XCTAssertEqual(lib.design("custom-y")!.boxes[0].radius, ShotStandard.radius)
    }

    // Spec: studio-recording R48.1
    func testStackingIsAutomaticScreensThenPeopleThenOverlays() {
        let d = ShotDesign(name: "S", boxes: [ShotBox(id: "chat", role: .chat, rect: rect(0, 0, 0.3, 0.3)),
                                              ShotBox(id: "cam", role: .myCamera, rect: rect(0.5, 0.5, 0.3, 0.3)),
                                              ShotBox(id: "share", role: .share, rect: rect(0, 0, 1, 1)),
                                              ShotBox(id: "spk", role: .activeSpeaker, rect: rect(0.1, 0.5, 0.3, 0.3)),
                                              ShotBox(id: "react", role: .reactions, rect: rect(0.8, 0, 0.2, 0.4))])
        XCTAssertEqual(ShotStandard.normalized(d).boxes.map(\.id), ["share", "cam", "spk", "chat", "react"], "added order kept inside a layer")
    }

    // Spec: studio-recording R48.3
    func testFlushBoxesAreSquareAndInnerBoxesAreRoundedWithABorder() {
        let flush = ShotStandard.normalized(ShotBox(role: .myCamera, rect: rect(0, 0, 0.5, 1)))
        XCTAssertEqual(flush.radius, 0); XCTAssertFalse(flush.border)
        let inner = ShotStandard.normalized(ShotBox(role: .myCamera, rect: rect(0.1, 0.1, 0.4, 0.4)))
        XCTAssertEqual(inner.radius, ShotStandard.radius); XCTAssertTrue(inner.border)
        let overlay = ShotStandard.normalized(ShotBox(role: .chat, rect: rect(0.1, 0.1, 0.3, 0.3), radius: 1, border: true))
        XCTAssertEqual(overlay.radius, 0); XCTAssertFalse(overlay.border)
    }

    // Spec: studio-recording R48.6
    func testAnEmptySceneStaysEmptyAndNormalizingTwiceChangesNothing() {
        let empty = ShotDesign(name: "E")
        XCTAssertEqual(ShotStandard.normalized(empty).boxes, [])
        XCTAssertFalse(empty.canSave)
        let once = ShotStandard.normalized(ShotBuiltIns.all[3])
        XCTAssertEqual(ShotStandard.normalized(once), once)
    }
}

// Spec: studio-recording R85. Every camera or person box of a built-in, preset or starting layout is 16:9 (equal unit width
// and height on the 16:9 canvas), inside the margins, the group centred; blur is only for a picture of another shape.
final class SixteenByNineBoxesTests: XCTestCase {
    private let eps = 1e-6
    private func isSixteenNine(_ r: UnitRect) -> Bool { abs(r.w - r.h) < eps }

    func testRowIsLargestSixteenByNineBoxesCentredInTheSafeArea() {
        let safe = ShotStandard.safeArea
        for n in 1...3 {
            let boxes = ShotStandard.row(count: n)
            XCTAssertEqual(boxes.count, n)
            XCTAssertTrue(boxes.allSatisfy(isSixteenNine))
            let left = boxes.first!.x - safe.x, right = safe.maxX - boxes.last!.maxX
            XCTAssertEqual(left, right, accuracy: eps, "centred horizontally")
            XCTAssertEqual(boxes[0].y - safe.y, safe.maxY - boxes[0].maxY, accuracy: eps, "centred vertically")
            XCTAssertGreaterThanOrEqual(boxes[0].y, safe.y - eps)
            for (a, b) in zip(boxes, boxes.dropFirst()) { XCTAssertEqual(b.x - a.maxX, ShotStandard.gap, accuracy: eps) }
            // As large as it can be: it touches the width or the height of the safe area.
            let total = boxes.last!.maxX - boxes.first!.x
            XCTAssertTrue(abs(total - safe.w) < eps || abs(boxes[0].h - safe.h) < eps)
        }
        XCTAssertTrue(ShotStandard.row(count: 0).isEmpty)
    }

    func testTwoCamerasSideBySideDoNotOverlapAndSitInsideTheMargins() {
        let two = ShotStandard.row(count: 2)
        XCTAssertGreaterThan(two[1].x, two[0].maxX)
        XCTAssertGreaterThanOrEqual(two[0].x, ShotStandard.margin - eps)
        XCTAssertLessThanOrEqual(two[1].maxX, 1 - ShotStandard.margin + eps)
        XCTAssertFalse(ShotStandard.isFlush(two[0]))
    }

    func testEveryStartingBoxAndPresetOfACameraIsSixteenByNine() {
        let combos = [RecordCombo(twoCameras: false, screen: false), RecordCombo(twoCameras: true, screen: false),
                      RecordCombo(twoCameras: false, screen: true), RecordCombo(twoCameras: true, screen: true)]
        for combo in combos {
            var sets = [RecordArrangementRules.defaults(combo)]
            sets += RecordLayoutRules.presets(combo).map(\.rects)
            for rects in sets {
                for (piece, r) in rects { XCTAssertTrue(isSixteenNine(r), "\(combo.key) \(piece) \(r)") }
            }
        }
    }

    func testBuiltInSideBySideAndTheTwoCameraPictureUseTheSameBoxes() {
        let pair = ShotStandard.row(count: 2)
        let boxes = ShotBuiltIns.design(ShotBuiltIns.sideBySideID)!.boxes
        XCTAssertEqual(boxes.map(\.rect), pair)
        XCTAssertEqual(CameraArrangement.sideBySide.rects.first, pair[0])
        XCTAssertEqual(CameraArrangement.sideBySide.rects.second, pair[1])
        for design in ShotBuiltIns.all {
            for box in design.boxes where ShotStandard.showsPerson(box.role) || box.role == .myCamera {
                XCTAssertTrue(isSixteenNine(box.rect), "\(design.id) \(box.id)")
            }
        }
    }

    // Spec: studio-recording R146
    func testDiscussionIsSixteenNineEvenlySpacedAndLinedUp() {
        let d = ShotStandard.discussion, a = ShotStandard.safeArea, e = 1e-9
        for r in [d.screen, d.first, d.second] { XCTAssertTrue(isSixteenNine(r)) }
        XCTAssertEqual(d.screen.x, a.x, accuracy: e); XCTAssertEqual(d.screen.y, a.y, accuracy: e); XCTAssertEqual(d.first.y, a.y, accuracy: e)
        XCTAssertEqual(d.first.maxX, a.maxX, accuracy: e); XCTAssertEqual(d.second.maxX, a.maxX, accuracy: e)
        XCTAssertEqual(d.second.maxY, a.maxY, accuracy: e); XCTAssertEqual(d.under.maxY, a.maxY, accuracy: e)
        XCTAssertEqual(d.under.w, d.screen.w, accuracy: e)
        XCTAssertEqual(d.first.x - d.screen.maxX, ShotStandard.gap, accuracy: e)
        XCTAssertEqual(d.under.y - d.screen.maxY, ShotStandard.gapY, accuracy: e)
        XCTAssertEqual(d.second.y - d.first.maxY, ShotStandard.gapY, accuracy: e)
        XCTAssertGreaterThan(d.screen.w, d.first.w, "the screen is the biggest")
        XCTAssertEqual(ShotBuiltIns.design(ShotBuiltIns.discussionID)?.boxes.map(\.role), [.share, .activeSpeaker, .secondSpeaker, .chat])
        XCTAssertFalse(ShotBuiltIns.design(ShotBuiltIns.discussionID)!.isForRecordMode)
    }

    // Spec: studio-recording R146
    func testDiscussionIsOfferedInAMeetingWithItsOwnKeyAndNotAlone() {
        func tiles(_ others: [PanelPerson]) -> [ShotTile] {
            ShotTileRules.tiles(others: others, owner: PanelPerson(id: SpeakerDwell.owner, name: "Me"), share: nil, recentSpeakers: [],
                                live: .myStage, corner: .bottomRight, widthFraction: 0.25)
        }
        XCTAssertEqual(tiles([PanelPerson(id: 10, name: "Ana")]).first { $0.label == "Discussion" }?.key, 6)
        XCTAssertFalse(tiles([]).contains { $0.label == "Discussion" })
        let rows = PanelListRules.rows(tiles: tiles([]), library: ShotLibrary(), mode: .meeting)
        XCTAssertEqual(rows.first { $0.name == "Discussion" }?.state, .unavailable("Needs someone else"))
        XCTAssertFalse(PanelListRules.rows(tiles: [], library: ShotLibrary(), mode: .record).contains { $0.name == "Discussion" })
    }

    func testASavedCopyOfTheOldHalvesIsTheNewStartingPlaceButOtherSavesStayTheOwners() {
        let two = RecordCombo(twoCameras: true, screen: false)
        let old = RecordArrangementRules.legacyDefaults(two)
        XCTAssertEqual(old[.camera1], UnitRect(x: 0, y: 0, w: 0.5, h: 1))
        var a = RecordArrangement()
        a.saved[two.key] = ["camera1": old[.camera1]!, "camera2": old[.camera2]!]
        XCTAssertEqual(a.rects(for: two), RecordArrangementRules.defaults(two))
        let mine = UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.3)
        a.saved[two.key] = ["camera1": mine]
        XCTAssertEqual(a.rects(for: two)[.camera1], mine)
    }
}
