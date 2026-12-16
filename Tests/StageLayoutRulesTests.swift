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
        XCTAssertEqual(names(set(true, 1)), ["Corner camera", "Side by side", "Camera large"])
        XCTAssertEqual(names(set(false, 2)), ["Side by side", "Main + corner"])
        XCTAssertEqual(names(set(true, 2)), ["Cameras on the side", "Corner cameras", "Cameras large"])
        XCTAssertEqual(names(set(false, 3)), names(set(false, 2)), "a third camera is ignored")
        XCTAssertEqual(names(set(true, 4)), names(set(true, 2)), "a fourth camera is ignored")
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
        XCTAssertEqual(cards.map(\.selected), [true, false, false])
        XCTAssertEqual(cards.map(\.edited), [true, false, false])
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
}
