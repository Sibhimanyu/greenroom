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
        lib.save(ShotDesign(id: "custom-y", name: "Y", boxes: [ShotBox(id: "a", role: .camera1, rect: rect(0.2, 0.2, 0.3, 0.3), radius: 0.9, border: false)],
                            background: ShotBackground(kind: .blurOfShare, colour: .body)))
        XCTAssertTrue(ShotStandard.isStandard(lib.design("custom-y")!))
        XCTAssertEqual(lib.design("custom-y")!.boxes[0].radius, ShotStandard.radius)
    }

    // Spec: studio-recording R48.1
    func testStackingIsAutomaticScreensThenPeopleThenOverlays() {
        let d = ShotDesign(name: "S", boxes: [ShotBox(id: "chat", role: .chat, rect: rect(0, 0, 0.3, 0.3)),
                                              ShotBox(id: "cam", role: .camera1, rect: rect(0.5, 0.5, 0.3, 0.3)),
                                              ShotBox(id: "share", role: .share, rect: rect(0, 0, 1, 1)),
                                              ShotBox(id: "spk", role: .activeSpeaker, rect: rect(0.1, 0.5, 0.3, 0.3)),
                                              ShotBox(id: "react", role: .reactions, rect: rect(0.8, 0, 0.2, 0.4))])
        XCTAssertEqual(ShotStandard.normalized(d).boxes.map(\.id), ["share", "cam", "spk", "chat", "react"], "added order kept inside a layer")
    }

    // Spec: studio-recording R48.3
    func testFlushBoxesAreSquareAndInnerBoxesAreRoundedWithABorder() {
        let flush = ShotStandard.normalized(ShotBox(role: .camera1, rect: rect(0, 0, 0.5, 1)))
        XCTAssertEqual(flush.radius, 0); XCTAssertFalse(flush.border)
        let inner = ShotStandard.normalized(ShotBox(role: .camera1, rect: rect(0.1, 0.1, 0.4, 0.4)))
        XCTAssertEqual(inner.radius, ShotStandard.radius); XCTAssertTrue(inner.border)
        let overlay = ShotStandard.normalized(ShotBox(role: .chat, rect: rect(0.1, 0.1, 0.3, 0.3), radius: 1, border: true))
        XCTAssertEqual(overlay.radius, 0); XCTAssertFalse(overlay.border)
    }

    // Spec: studio-recording R48.2
    func testASecondCameraAlwaysFollowsTheSpeaker() {
        let d = ShotStandard.normalized(ShotDesign(name: "C", boxes: [ShotBox(role: .camera2, rect: rect(0.1, 0.1, 0.4, 0.4)),
                                                                    ShotBox(role: .camera1, rect: rect(0.5, 0.1, 0.4, 0.4), followSpeaker: true)]))
        XCTAssertTrue(d.boxes.first { $0.role == .camera2 }!.follows)
        XCTAssertFalse(d.boxes.first { $0.role == .camera1 }!.follows)
        XCTAssertTrue(ShotLibrary().hasFollowingSecondCamera, "the built-in second-camera scenes follow")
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
