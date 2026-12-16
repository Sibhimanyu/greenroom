import XCTest

final class StageLayoutRulesTests: XCTestCase {
    typealias R = StageLayoutRules

    private func set(_ screen: Bool, _ n: Int) -> R.Sources {
        R.Sources(screen: screen, cameras: (0..<n).map { "cam\($0)" })
    }
    private func names(_ s: R.Sources) -> [String] { R.presets(s).map(\.name) }

    func testPresetsPerSourceSet() {
        XCTAssertEqual(names(set(false, 0)), [])
        XCTAssertEqual(names(set(true, 0)), ["Full screen"])
        XCTAssertEqual(names(set(false, 1)), ["Full camera"])
        XCTAssertEqual(names(set(true, 1)), ["Corner camera", "Side by side", "Camera large", "Tall camera", "Speaker large"])
        XCTAssertEqual(names(set(false, 2)), ["Side by side", "Main + corner", "Side by side, tall", "Main + strip"])
        XCTAssertEqual(names(set(true, 2)), ["Cameras on the side", "Corner cameras", "Cameras large", "Camera column", "Speaker large"])
        XCTAssertEqual(names(set(false, 3)), names(set(false, 2)), "a third camera is ignored")
        XCTAssertEqual(names(set(true, 4)), names(set(true, 2)), "a fourth camera is ignored")
    }

    private let tighter: [(screen: Bool, n: Int, ids: [String])] = [
        (true, 2, ["screenCameraColumn", "speakerLarge"]),
        (true, 1, ["screenTallCamera", "speakerLarge"]),
        (false, 2, ["sideBySideTall", "mainStrip"]),
    ]

    func testTheTighterPresetsComeAfterTheExistingOnes() {
        XCTAssertEqual(R.presets(set(true, 1)).map(\.id), ["corner", "split", "cameraLarge", "screenTallCamera", "speakerLarge"])
        XCTAssertEqual(R.presets(set(false, 2)).map(\.id), ["sideBySide", "mainCorner", "sideBySideTall", "mainStrip"])
        XCTAssertEqual(R.presets(set(true, 2)).map(\.id), ["camerasSide", "cornerCameras", "camerasLarge", "screenCameraColumn", "speakerLarge"])
        XCTAssertEqual(R.resolvedID(set(true, 1), chosen: nil), "corner")
        XCTAssertEqual(R.resolvedID(set(true, 2), chosen: nil), "camerasSide")
        XCTAssertEqual(R.resolvedID(set(false, 2), chosen: nil), "sideBySide")
        for screen in [false, true] { for n in 0...2 {
            let ids = R.presets(set(screen, n)).map(\.id)
            XCTAssertEqual(Set(ids).count, ids.count, "ids are unique in a set")
        } }
    }

    func testTheTighterPresetsKeepToTheSafeAreaWithoutOverlapAndScreensAre16by9() throws {
        let safe = ShotStandard.safeArea, e = 1e-9
        for (screen, n, ids) in tighter {
            for id in ids {
                let layout = try XCTUnwrap(R.presets(set(screen, n)).first { $0.id == id }, "\(id) \(screen) \(n)")
                XCTAssertEqual(Set(layout.boxes.map(\.slot)), Set(set(screen, n).slots))
                if screen { XCTAssertEqual(layout.boxes.first?.slot, .screen, "the screen is drawn first") }
                for box in layout.boxes {
                    let r = box.rect
                    XCTAssertGreaterThanOrEqual(r.x, safe.x - e, id); XCTAssertGreaterThanOrEqual(r.y, safe.y - e, id)
                    XCTAssertLessThanOrEqual(r.x + r.w, safe.x + safe.w + e, id); XCTAssertLessThanOrEqual(r.y + r.h, safe.y + safe.h + e, id)
                    if box.slot == .screen { XCTAssertEqual(r.w * 1920, r.h * 1080 * 16 / 9, accuracy: 1e-6, "\(id) screen is 16:9") }
                }
                for (i, a) in layout.boxes.enumerated() { for b in layout.boxes[(i + 1)...] {
                    let w = min(a.rect.x + a.rect.w, b.rect.x + b.rect.w) - max(a.rect.x, b.rect.x)
                    let h = min(a.rect.y + a.rect.h, b.rect.y + b.rect.h) - max(a.rect.y, b.rect.y)
                    XCTAssertFalse(w > e && h > e, "\(id): \(a.slot) overlaps \(b.slot)")
                } }
                // Each fills one edge to the margin: the right edge (or the bottom) lands on the standard margin.
                XCTAssertEqual(layout.boxes.map { $0.rect.x + $0.rect.w }.max()!, 1 - ShotStandard.margin, accuracy: e, id)
            }
        }
    }

    func testTheTighterPresetsMatchTheOwnersPixels() throws {
        func px(_ screen: Bool, _ n: Int, _ id: String, _ slot: R.Slot) throws -> [Double] {
            let r = try XCTUnwrap(R.presets(set(screen, n)).first { $0.id == id }?.rect(of: slot))
            return [r.x * 1920, r.y * 1080, r.w * 1920, r.h * 1080]
        }
        func close(_ a: [Double], _ b: [Double], _ what: String) {
            for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: 2.5, what) }
        }
        close(try px(true, 2, "screenCameraColumn", .screen), [38, 169, 1320, 743], "column screen")
        close(try px(true, 2, "screenCameraColumn", .camera(0)), [1396, 38, 486, 483], "column cam0")
        close(try px(true, 2, "screenCameraColumn", .camera(1)), [1396, 559, 486, 483], "column cam1")
        close(try px(true, 2, "speakerLarge", .camera(0)), [38, 38, 820, 1004], "speaker cam0")
        close(try px(true, 2, "speakerLarge", .screen), [896, 38, 986, 555], "speaker screen")
        close(try px(true, 2, "speakerLarge", .camera(1)), [896, 631, 986, 411], "speaker cam1")
        close(try px(true, 1, "screenTallCamera", .screen), [38, 241.65, 1060.8, 596.7], "tall screen")
        close(try px(true, 1, "screenTallCamera", .camera(0)), [1138, 38, 744, 1004], "tall cam")
        close(try px(true, 1, "speakerLarge", .camera(0)), [38, 38, 902, 1004], "speaker1 cam")
        close(try px(true, 1, "speakerLarge", .screen), [978, 286, 904, 509], "speaker1 screen")
        close(try px(false, 2, "sideBySideTall", .camera(0)), [38, 38, 902, 1004], "tall pair 0")
        close(try px(false, 2, "sideBySideTall", .camera(1)), [978, 38, 902, 1004], "tall pair 1")
        close(try px(false, 2, "mainStrip", .camera(0)), [38, 38, 1060.8, 1004], "main")
        close(try px(false, 2, "mainStrip", .camera(1)), [1138, 38, 744, 1004], "strip")
    }

    func testTheCardsCopeWithFiveLayouts() {
        let cards = R.cards(set(true, 2), chosen: nil, overrides: .init())
        XCTAssertEqual(cards.count, 5)
        XCTAssertEqual(cards.filter(\.selected).map(\.id), ["camerasSide"])
        XCTAssertEqual(Set(cards.map(\.id)).count, 5)
    }

    func testScreenAndOneCameraKeepsRecordGeometry() {
        let record = RecordLayoutRules.presets(RecordCombo(twoCameras: false, screen: true))
        let stage = R.presets(set(true, 1))
        for (a, b) in zip(record, stage) {
            XCTAssertEqual(a.id, b.id)
            XCTAssertEqual(b.rect(of: .screen), a.rects[.screen])
            XCTAssertEqual(b.rect(of: .camera(0)), a.rects[.camera1])
        }
    }

    func testEveryBoxIsOnTheCanvasAndEverySlotHasABox() {
        for screen in [false, true] {
            for n in 0...2 {
                let s = set(screen, n)
                for layout in R.presets(s) {
                    XCTAssertEqual(Set(layout.boxes.map(\.slot)), Set(s.slots), "\(layout.id) \(s.signature)")
                    for box in layout.boxes {
                        let r = box.rect
                        XCTAssertGreaterThanOrEqual(r.x, -1e-9); XCTAssertGreaterThanOrEqual(r.y, -1e-9)
                        XCTAssertLessThanOrEqual(r.x + r.w, 1 + 1e-9); XCTAssertLessThanOrEqual(r.y + r.h, 1 + 1e-9)
                    }
                }
            }
        }
    }

    func testCamerasBeyondTwoAreIgnored() {
        XCTAssertEqual(R.Sources(screen: false, cameras: ["a", "b", "c"]).cameras.count, RecordCameraRules.maxCameras)
        XCTAssertEqual(RecordCameraRules.maxCameras, 2)
    }

    func testSetChangeKeepsTheSameIDElseFirst() {
        XCTAssertEqual(R.resolvedID(set(true, 1), chosen: "split"), "split")
        XCTAssertEqual(R.resolvedID(set(true, 1), chosen: "grid"), "corner")
        XCTAssertNil(R.resolvedID(set(false, 0), chosen: "grid"))
        XCTAssertEqual(R.resolvedID(set(false, 2), chosen: nil), "sideBySide")
    }

    func testOverrideAppliesAndResets() throws {
        let s = set(true, 1)
        let moved = UnitRect(x: 0.1, y: 0.1, w: 0.2, h: 0.2)
        var o = R.Overrides()
        XCTAssertFalse(o.isEdited(s, "corner"))
        o = o.setting(.camera(0), moved, s, "corner")
        XCTAssertTrue(o.isEdited(s, "corner"))
        let shown = try XCTUnwrap(R.layout(s, chosen: "corner", overrides: o))
        XCTAssertTrue(shown.edited)
        XCTAssertEqual(shown.rect(of: .camera(0)), moved)
        XCTAssertEqual(shown.rect(of: .screen), R.presets(s)[0].rect(of: .screen))
        // another layout and another set are untouched
        XCTAssertFalse(try XCTUnwrap(R.layout(s, chosen: "split", overrides: o)).edited)
        XCTAssertFalse(try XCTUnwrap(R.layout(set(true, 2), chosen: "corner", overrides: o)).edited)
        o = o.resetting(s, "corner")
        XCTAssertFalse(o.isEdited(s, "corner"))
        XCTAssertEqual(R.layout(s, chosen: "corner", overrides: o), R.presets(s)[0])
    }

    func testOverrideIsClamped() throws {
        let s = set(false, 2)
        let o = R.Overrides().setting(.camera(1), UnitRect(x: 0.9, y: 0.9, w: 0.5, h: 0.5), s, "sideBySide")
        let r = try XCTUnwrap(R.layout(s, chosen: "sideBySide", overrides: o)?.rect(of: .camera(1)))
        XCTAssertLessThanOrEqual(r.x + r.w, 1 + 1e-9)
        XCTAssertLessThanOrEqual(r.y + r.h, 1 + 1e-9)
    }

    func testSignatureIsStableAndDistinguishesSets() {
        XCTAssertEqual(set(true, 2).signature, set(true, 2).signature)
        XCTAssertNotEqual(set(true, 2).signature, set(false, 2).signature)
        XCTAssertNotEqual(R.Sources(screen: false, cameras: ["a", "b"]).signature, R.Sources(screen: false, cameras: ["b", "a"]).signature)
        XCTAssertNotEqual(R.Sources(screen: false, cameras: ["a"]).signature, R.Sources(screen: false, cameras: ["a", "b"]).signature)
    }

    func testOverridesRoundTripThroughJSON() throws {
        let s = set(true, 1)
        let o = R.Overrides().setting(.screen, UnitRect(x: 0.1, y: 0.1, w: 0.5, h: 0.5), s, "corner")
        let back = try JSONDecoder().decode(R.Overrides.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back, o)
    }

    func testCardsAndProgramDrawTheSameRects() throws {
        let s = set(true, 2)
        let o = R.Overrides().setting(.camera(0), UnitRect(x: 0.1, y: 0.1, w: 0.2, h: 0.2), s, "camerasSide")
        let cards = R.cards(s, chosen: "camerasSide", overrides: o)
        XCTAssertEqual(cards.map(\.selected), [true, false, false, false, false])
        XCTAssertEqual(cards.map(\.edited), [true, false, false, false, false])
        let shown = R.design(R.layout(s, chosen: "camerasSide", overrides: o))
        XCTAssertEqual(cards[0].design.boxes.map(\.rect), shown.boxes.map(\.rect))
    }

    func testProgramDesignHasNoBoxesForAnEmptySet() {
        XCTAssertTrue(R.design(R.layout(set(false, 0), chosen: nil, overrides: R.Overrides())).boxes.isEmpty)
    }

    func testDesignHasOneBoxPerSlot() throws {
        let layout = try XCTUnwrap(R.layout(set(true, 2), chosen: nil, overrides: R.Overrides()))
        XCTAssertEqual(R.design(layout).boxes.count, 3)
    }

    // Owner 2026-12-16: Stage layouts should fill the frame. A 1080p camera fills every camera box of every preset.
    func testEveryCameraBoxFillsForA1080pCameraOnA1080pCanvas() {
        for screen in [false, true] {
            for n in 1...2 {
                for layout in R.presets(set(screen, n)) {
                    for box in layout.boxes {
                        guard case .camera = box.slot else { continue }
                        let size = CGSize(width: box.rect.w * 1920, height: box.rect.h * 1080)
                        XCTAssertEqual(PictureFitRules.way(source: CGSize(width: 1920, height: 1080), box: size, wantsFill: true), .fill,
                                       "\(layout.id) \(box.slot.key) \(size)")
                    }
                }
            }
        }
    }
}
