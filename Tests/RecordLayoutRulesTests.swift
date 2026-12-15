import XCTest

// Spec: studio-recording R77, Record mode: the Recording tile chooses the layout for the number of sources.
final class RecordLayoutRulesTests: XCTestCase {
    private let one = RecordCombo(twoCameras: false, screen: false)
    private let two = RecordCombo(twoCameras: true, screen: false)
    private let screenOne = RecordCombo(twoCameras: false, screen: true)
    private let screenTwo = RecordCombo(twoCameras: true, screen: true)
    private var all: [RecordCombo] { [one, two, screenOne, screenTwo] }
    private let eps = 1e-6

    private func preset(_ id: String, _ combo: RecordCombo) -> RecordLayoutRules.Preset {
        RecordLayoutRules.presets(combo).first { $0.id == id }!
    }

    // Spec: studio-recording R77.2
    func testEachComboOffersItsRecommendedLayoutsStartingWithTheDefault() {
        XCTAssertEqual(RecordLayoutRules.presets(one).map(\.title), ["Full frame"])   // R119: Framed is gone
        XCTAssertEqual(RecordLayoutRules.presets(two).map(\.title), ["Side by side", "Picture in picture"])
        XCTAssertEqual(RecordLayoutRules.presets(screenOne).map(\.title), ["Corner camera", "Side by side", "Camera large"])
        XCTAssertEqual(RecordLayoutRules.presets(screenTwo).map(\.title), ["Two corners", "Cameras stacked"])
        for combo in all {
            let first = RecordLayoutRules.defaultPreset(combo)
            for piece in combo.pieces {
                XCTAssertTrue(first.rects[piece]!.isClose(to: RecordArrangementRules.defaults(combo)[piece]!), "\(combo.key) \(piece)")
            }
        }
    }

    // Spec: studio-recording R77.2
    func testEveryPresetHasABoxPerPieceInsideTheCanvasAndTheMargins() {
        let m = ShotStandard.margin, mY = ShotStandard.marginY
        for combo in all {
            for p in RecordLayoutRules.presets(combo) {
                XCTAssertEqual(Set(p.rects.keys), Set(combo.pieces), "\(combo.key) \(p.id)")
                for (piece, r) in p.rects {
                    let name = "\(combo.key) \(p.id) \(piece)"
                    XCTAssertGreaterThanOrEqual(r.w, ShotBox.minimum, name)
                    XCTAssertGreaterThanOrEqual(r.h, ShotBox.minimum, name)
                    XCTAssertGreaterThanOrEqual(r.x, -eps, name); XCTAssertGreaterThanOrEqual(r.y, -eps, name)
                    XCTAssertLessThanOrEqual(r.maxX, 1 + eps, name); XCTAssertLessThanOrEqual(r.maxY, 1 + eps, name)
                    // Each edge is on the canvas edge (flush) or at least the standard margin in.
                    func edge(_ v: Double, _ margin: Double, _ far: Double) -> Bool { abs(v - far) < 0.002 || abs(v - far) >= margin - eps }
                    XCTAssertTrue(edge(r.x, m, 0) && edge(r.maxX, m, 1) && edge(r.y, mY, 0) && edge(r.maxY, mY, 1), name)
                }
            }
        }
    }

    // Spec: studio-recording R77.2
    func testBoxesKeepTheStandardGapUnlessTheyOverlapOrMeetFlush() {
        let gap = min(ShotStandard.gap, ShotStandard.gapY)
        for combo in all {
            for p in RecordLayoutRules.presets(combo) {
                let items = Array(p.rects)
                for i in items.indices {
                    for j in items.indices where j > i {
                        let a = items[i].value, b = items[j].value
                        if ShotStandard.isFlush(a) || ShotStandard.isFlush(b) { continue }
                        let dx = max(a.x - b.maxX, b.x - a.maxX), dy = max(a.y - b.maxY, b.y - a.maxY)
                        XCTAssertGreaterThanOrEqual(max(dx, dy), gap - eps, "\(combo.key) \(p.id) \(items[i].key) \(items[j].key)")
                    }
                }
            }
        }
    }

    // Spec: studio-recording R77.2
    func testSideBySideWithAScreenIsTwoThirdsAndOneThirdSixteenByNineAndCentred() {
        let p = preset("split", screenOne)
        let s = p.rects[.screen]!, c = p.rects[.camera1]!
        XCTAssertEqual(s.w / c.w, 2, accuracy: 1e-6)
        XCTAssertEqual(s.w, s.h, accuracy: eps, "16:9 on a 16:9 canvas")
        XCTAssertEqual(c.w, c.h, accuracy: eps)
        XCTAssertEqual(s.midY, 0.5, accuracy: eps); XCTAssertEqual(c.midY, 0.5, accuracy: eps)
        XCTAssertEqual(c.x - s.maxX, ShotStandard.gap, accuracy: eps)
        XCTAssertLessThan(s.maxX, c.x)
    }

    // Spec: studio-recording R77.2
    func testStackedCamerasAreAsTallAsTheScreenAndKeepTheGap() {
        let p = preset("stacked", screenTwo)
        let s = p.rects[.screen]!, a = p.rects[.camera1]!, b = p.rects[.camera2]!
        XCTAssertEqual(a.y, s.y, accuracy: eps)
        XCTAssertEqual(b.maxY, s.maxY, accuracy: eps)
        XCTAssertEqual(b.y - a.maxY, ShotStandard.gapY, accuracy: eps)
        XCTAssertEqual(a.x - s.maxX, ShotStandard.gap, accuracy: eps)
        XCTAssertEqual(a.maxX, 1 - ShotStandard.margin, accuracy: eps)
    }

    // Spec: studio-recording R77.3
    func testChoosingAPresetSetsThatCombosPlacesAndTheOtherCombosKeepTheirs() {
        let moved = UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.3)
        let start = RecordArrangement().setting(.camera1, moved, screenTwo)
        let pick = preset("split", screenOne)
        let a = RecordLayoutRules.applying(pick, to: start, screenOne)
        XCTAssertEqual(a.rects(for: screenOne)[.screen]!, pick.rects[.screen]!)
        XCTAssertEqual(a.rects(for: screenOne)[.camera1]!, pick.rects[.camera1]!)
        XCTAssertEqual(a.rects(for: screenTwo)[.camera1], moved, "another combo is not touched")
        XCTAssertEqual(RecordLayoutRules.current(a, screenOne)?.id, "split")
    }

    // Spec: studio-recording R77.3
    func testChoosingPictureInPictureReplacesEarlierDragsAndPutsCameraTwoOnTop() {
        var a = RecordArrangement().setting(.camera2, UnitRect(x: 0.2, y: 0.2, w: 0.3, h: 0.3), two)
        a = a.setting(.camera1, UnitRect(x: 0.3, y: 0.3, w: 0.3, h: 0.3), two)   // camera 1 now on top
        a = RecordLayoutRules.applying(preset("inset", two), to: a, two)
        XCTAssertEqual(a.rects(for: two)[.camera1]!, UnitRect(x: 0, y: 0, w: 1, h: 1))
        XCTAssertEqual(a.rects(for: two)[.camera2]!, ShotStandard.cornerCamera)
        XCTAssertEqual(a.drawOrder(two), [.camera1, .camera2])
        XCTAssertEqual(RecordLayoutRules.current(a, two)?.id, "inset")
        let design = RecordArrangementRules.design(combo: two, arrangement: a)
        XCTAssertEqual(design.boxes.map(\.role), [.mainCamera, .secondCamera])
    }

    // Spec: studio-recording R77.3
    func testChoosingTheDefaultPresetStoresNothing() {
        let dragged = RecordArrangement().setting(.camera1, UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.3), screenOne)
        let a = RecordLayoutRules.applying(RecordLayoutRules.defaultPreset(screenOne), to: dragged, screenOne)
        XCTAssertNil(a.saved[screenOne.key])
        XCTAssertFalse(a.differsFromDefaults(screenOne))
        XCTAssertEqual(RecordLayoutRules.current(a, screenOne)?.id, "corner")
        XCTAssertEqual(RecordLayoutRules.current(RecordArrangement(), one)?.id, "full", "nothing saved is the default preset")
    }

    // Spec: studio-recording R77.3
    func testChoosingAPresetThenResetGoesBackToTheDefault() {
        // R119: one camera has no second preset any more; two cameras show the same rule.
        let a = RecordLayoutRules.applying(preset("inset", two), to: RecordArrangement(), two)
        XCTAssertEqual(RecordLayoutRules.current(a, two)?.id, "inset")
        XCTAssertTrue(a.differsFromDefaults(two))
        let reset = a.resetting(two)
        XCTAssertEqual(RecordLayoutRules.current(reset, two)?.id, "sideBySide")
    }

    // Spec: studio-recording R77.4
    func testDraggingAfterAPresetMakesItCustomAndResetReturnsToTheDefaultPreset() {
        var a = RecordLayoutRules.applying(preset("cameraLarge", screenOne), to: RecordArrangement(), screenOne)
        XCTAssertEqual(RecordLayoutRules.currentTitle(a, screenOne), "Camera large")
        let r = a.rects(for: screenOne)[.camera1]!
        a = a.setting(.camera1, UnitRect(x: r.x + 0.05, y: r.y, w: r.w, h: r.h), screenOne)
        XCTAssertNil(RecordLayoutRules.current(a, screenOne))
        XCTAssertEqual(RecordLayoutRules.currentTitle(a, screenOne), "Custom")
        XCTAssertEqual(RecordLayoutRules.tileValue(a, screenOne, cameraOff: false), "Custom")
        a = a.resetting(screenOne)
        XCTAssertEqual(RecordLayoutRules.currentTitle(a, screenOne), "Corner camera")
    }

    // Spec: studio-recording R77.4
    func testTouchingTheOrderOfTwoOverlappingCamerasInPictureInPictureIsCustomToo() {
        var a = RecordLayoutRules.applying(preset("inset", two), to: RecordArrangement(), two)
        // Camera 1 touched without moving: same places, but now on top of the small one.
        a = a.setting(.camera1, UnitRect(x: 0, y: 0, w: 1, h: 1), two)
        XCTAssertNil(RecordLayoutRules.current(a, two))
    }

    // Spec: studio-recording R77.1
    func testTheTileValueNamesTheLayoutOrWhatTheRecordingIs() {
        let a = RecordArrangement()
        XCTAssertEqual(RecordLayoutRules.tileValue(a, screenOne, cameraOff: false), "Corner camera")
        XCTAssertEqual(RecordLayoutRules.tileValue(a, one, cameraOff: false), "Full frame")
        XCTAssertEqual(RecordLayoutRules.tileValue(a, screenOne, cameraOff: true), "Screen only")
        XCTAssertEqual(RecordLayoutRules.tileValue(a, one, cameraOff: true), "Nothing yet")
        for combo in all { for p in RecordLayoutRules.presets(combo) { XCTAssertLessThanOrEqual(p.short.count, 13, p.id) } }
    }

    // Spec: studio-recording R77.1, R77.5
    func testTrivialStatesHaveNoLayoutsAndSayWhy() {
        XCTAssertNil(RecordLayoutRules.emptyNote(cameraOff: false, sharing: true))
        XCTAssertTrue(RecordLayoutRules.emptyNote(cameraOff: true, sharing: true)!.contains("screen"))
        XCTAssertNotNil(RecordLayoutRules.emptyNote(cameraOff: true, sharing: false))
        XCTAssertEqual(RecordLayoutRules.sections(combo: one, cameraOff: false), [.folder], "R119: one camera, nothing to arrange")
        XCTAssertEqual(RecordLayoutRules.sections(combo: screenOne, cameraOff: false), [.layouts, .shape, .folder])
        XCTAssertEqual(RecordLayoutRules.sections(combo: screenOne, cameraOff: true), [.folder], "no camera: nothing to arrange")
        // Spec: R77.6: Side by side keeps the camera off the screen, so there is no shape to pick.
        let side = RecordLayoutRules.presets(screenOne).first { $0.title == "Side by side" }!
        let sideBySide = RecordLayoutRules.applying(side, to: RecordArrangement(), screenOne)
        XCTAssertEqual(RecordLayoutRules.sections(combo: screenOne, cameraOff: false, arrangement: sideBySide), [.layouts, .folder])
    }

    // Spec: studio-recording R77.2
    func testTheCardsDrawTheProgramsOwnLookFlushBoxesSquare() {
        let d = RecordLayoutRules.design(preset("corner", screenOne), screenOne)
        XCTAssertEqual(d.boxes.map(\.role), [.share, .mainCamera])
        XCTAssertEqual(d.boxes[0].radius, 0)      // the screen fills the canvas: flush, square
        XCTAssertEqual(d.boxes[1].radius, ShotStandard.radius)
        XCTAssertTrue(d.boxes[1].border)
    }

    func testWordsNeverSayClassOrMeeting() {
        var words = [RecordLayoutRules.customTitle]
        for combo in all {
            words.append(RecordLayoutRules.sourcesTitle(combo))
            words += RecordLayoutRules.presets(combo).flatMap { [$0.title, $0.short] }
        }
        words += [RecordLayoutRules.emptyNote(cameraOff: true, sharing: true)!, RecordLayoutRules.emptyNote(cameraOff: true, sharing: false)!]
        for w in words {
            XCTAssertFalse(w.localizedCaseInsensitiveContains("class"), w)
            XCTAssertFalse(w.localizedCaseInsensitiveContains("meeting"), w)
        }
    }

    // Spec: studio-recording R119 (owner: "this two options is unwanted")
    func testOneCameraAloneIsFullFrameWithNothingToChoose() {
        XCTAssertFalse(RecordArrangementRules.isArrangeable(one))
        XCTAssertEqual(RecordLayoutRules.presets(one).map(\.id), ["full"])
        XCTAssertTrue(RecordLayoutRules.cards(RecordArrangement(), one).isEmpty, "no Layout cards on Home or the Stage console")
        XCTAssertFalse(RecordLayoutRules.sections(combo: one, cameraOff: false).contains(.layouts))
        // A place saved by an older build (the old Framed) no longer shrinks the camera.
        var saved = RecordArrangement()
        saved.saved[one.key] = [RecordPiece.camera1.rawValue: UnitRect(x: 0.1, y: 0.1, w: 0.8, h: 0.8)]
        XCTAssertEqual(saved.rects(for: one), RecordArrangementRules.defaults(one))
        // With two pieces the choices stay.
        XCTAssertTrue(RecordArrangementRules.isArrangeable(RecordCombo(twoCameras: false, screen: true)))
    }
}
