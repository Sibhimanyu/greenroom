import XCTest

// Spec: studio-recording R84: the arranger outlines are the rectangles the program draws, one truth.
final class ShotOutlineRulesTests: XCTestCase {
    private let lib = ShotLibrary()
    private let program = DirectorRules.programSize

    /// The owner shares the screen with the camera on.
    private var ownerSharing: DirectorSources {
        DirectorSources(ownerCameraOn: true, ownerScreenOn: true, shareOn: false, sharer: SpeakerDwell.owner)
    }

    private func outlines(_ shot: Shot, _ sources: DirectorSources? = nil, shape: RecordingCameraShape = .rounded,
                          count: Int = 1) -> [ShotOutlineRules.Outline] {
        ShotOutlineRules.outlines(of: shot, sources: sources ?? ownerSharing, cameraShape: shape, cameraCount: count)
    }

    /// What `ShotDrawing.designPicture` draws for the Rounded standard look: each resolved box's own rectangle.
    private func drawn(_ shot: Shot, _ sources: DirectorSources? = nil) -> [(id: String, rect: UnitRect)] {
        ShotDesignRules.resolve(shot, sources ?? ownerSharing).boxes.filter { !$0.role.isOverlay }
            .map { ($0.id, ShotOutlineRules.unit($0.rect)) }
    }

    private func assertSame(_ shot: Shot, _ sources: DirectorSources? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let o = outlines(shot, sources), d = drawn(shot, sources)
        XCTAssertEqual(o.map(\.id), d.map(\.id), file: file, line: line)
        XCTAssertEqual(o.map(\.rect), d.map(\.rect), file: file, line: line)
    }

    private func shareCamera(_ library: ShotLibrary? = nil) -> ShotDesign { (library ?? lib).design(ShotBuiltIns.shareCameraID)! }

    // MARK: Rounded: the outline is the drawn box, for each kind of shot on air

    func testUneditedShareCameraWithAMenuCornerOutlinesTheCornerTheProgramDraws() {
        let shot = Shot(shareCamera()).movingCorner(to: .topLeft, widthFraction: 0.3)
        assertSame(shot)
        let cam = outlines(shot).first { $0.role == .sharer }!
        XCTAssertEqual(cam.rect, ShotStandard.cornerRect(corner: .topLeft, widthFraction: 0.3))
        XCTAssertNotEqual(cam.rect, shareCamera().boxes[1].rect, "the library's copy is not what is on air")
    }

    func testEditedShareCameraOutlinesTheEditedBox() {
        var l = lib
        let edited = MeetingArrangeRules.applying(UnitRect(x: 0.5, y: 0.4, w: 0.3, h: 0.5), toBox: "shareCamera-2", in: shareCamera())!
        l.save(edited)
        assertSame(Shot(l.design(ShotBuiltIns.shareCameraID)!))
        XCTAssertEqual(outlines(Shot(l.design(ShotBuiltIns.shareCameraID)!)).last?.rect, l.design(ShotBuiltIns.shareCameraID)!.boxes[1].rect)
    }

    func testShareCameraCastToAnotherPerson() {
        var s = ownerSharing
        s.people = [7]
        let shot = Shot(shareCamera(), cast: ShotCast(sharer: 7))
        assertSame(shot, s)
        XCTAssertEqual(outlines(shot, s).count, 2)
    }

    func testMeIsTheWholePictureAndOthersUnchanged() {
        assertSame(.myStage)
        assertSame(.everyone)
        XCTAssertEqual(outlines(.myStage).map(\.rect), [UnitRect(x: 0, y: 0, w: 1, h: 1)])
    }

    func testAnEmptyBoxIsNotOutlinedBecauseNothingIsDrawnThere() {
        // Nobody shares: the Sharer's camera is empty and Share + camera falls back to Me; no outline for a box that is not drawn.
        let none = DirectorSources(ownerCameraOn: true)
        let o = outlines(Shot(shareCamera()), none)
        XCTAssertTrue(o.isEmpty, "the picture is the Me fallback, which is no box of the design")
    }

    func testChatAndReactionsAreNotOutlined() {
        let d = ShotDesign(id: "custom-c", name: "C", boxes: [ShotBox(role: .myScreen, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
                                                              ShotBox(id: "chat", role: .chat, rect: UnitRect(x: 0, y: 0.6, w: 0.3, h: 0.4))])
        var s = ownerSharing; s.chatOn = true
        XCTAssertFalse(outlines(Shot(d), s).contains { $0.role == .chat })
    }

    // MARK: Record mode obeys the same rule

    func testRecordArrangementOutlinesAreThePiecesTheProgramDraws() {
        let combo = RecordCombo(twoCameras: false, screen: true)
        var arrangement = RecordArrangement()
        arrangement = arrangement.setting(.camera1, UnitRect(x: 0.6, y: 0.5, w: 0.3, h: 0.4), combo)
        let shot = Shot(RecordArrangementRules.design(combo: combo, arrangement: arrangement))
        let s = DirectorSources(ownerCameraOn: true, ownerScreenOn: true)
        assertSame(shot, s)
        let o = outlines(shot, s)
        XCTAssertEqual(o.compactMap { RecordPiece(boxID: $0.id) }, [.screen, .camera1])
        XCTAssertEqual(o.last?.rect, UnitRect(x: 0.6, y: 0.5, w: 0.3, h: 0.4))
    }

    func testRecordCameraShapedOverTheScreenIsOutlinedByItsShape() {
        let combo = RecordCombo(twoCameras: false, screen: true)
        var arrangement = RecordArrangement()
        arrangement = arrangement.setting(.camera1, UnitRect(x: 0.6, y: 0.4, w: 0.3, h: 0.3), combo)   // 576x324 px: wider than tall
        let shot = Shot(RecordArrangementRules.design(combo: combo, arrangement: arrangement))
        let s = DirectorSources(ownerCameraOn: true, ownerScreenOn: true)
        let circle = outlines(shot, s, shape: .circle).last!.rect
        XCTAssertEqual(circle.w * program.width, circle.h * program.height, accuracy: 0.5, "a circle's square")
    }

    // MARK: Shapes: the outline is where the camera is drawn

    private func ci(_ r: UnitRect) -> CGRect {
        CGRect(x: r.x * program.width, y: program.height - r.maxY * program.height, width: r.w * program.width, height: r.h * program.height)
    }

    private func sharerBox(_ rect: UnitRect) -> Shot {
        var d = shareCamera()
        d.boxes[1].rect = rect
        return Shot(d)
    }

    func testCutoutNearTheBottomIsOutlinedWhereItStandsOnTheEdge() {
        let box = UnitRect(x: 0.6, y: 0.74, w: 0.25, h: 0.22)   // bottom at 0.96: within the 6% snap
        let o = outlines(sharerBox(box), shape: .cutout).last!.rect
        XCTAssertEqual(o.maxY, 1, accuracy: 1e-9, "the person stands on the bottom edge, so the outline does")
        XCTAssertEqual(o.h, box.h, accuracy: 1e-9)
        XCTAssertEqual(o.x, box.x, accuracy: 1e-9)
        // And it is exactly the slot the drawing fills (Core Image space).
        let slot = CameraShapeRules.slots(.cutout, in: ci(box), canvas: CGRect(origin: .zero, size: program), count: 1)[0]
        XCTAssertEqual(ci(o), slot)
    }

    func testCutoutAwayFromTheBottomKeepsItsBox() {
        let box = UnitRect(x: 0.6, y: 0.5, w: 0.25, h: 0.3)
        XCTAssertEqual(outlines(sharerBox(box), shape: .cutout).last?.rect, box)
    }

    func testTheDrawnPersonNeverLeavesTheOutline() {
        for box in [UnitRect(x: 0.66, y: 0.62, w: 0.2, h: 0.24), UnitRect(x: 0.55, y: 0.5, w: 0.27, h: 0.42),
                    UnitRect(x: 0.7, y: 0.75, w: 0.25, h: 0.22)] {
            let canvas = CGRect(origin: .zero, size: program)
            let slot = CameraShapeRules.slots(.cutout, in: ci(box), canvas: canvas, count: 1)[0]
            let person = CameraShapeRules.zoomedSlot(slot).intersection(slot)   // drawn cropped to the slot
            let outline = ci(outlines(sharerBox(box), shape: .cutout).last!.rect)
            XCTAssertTrue(outline.insetBy(dx: -0.001, dy: -0.001).contains(person), "\(box)")
        }
    }

    func testCircleIsOutlinedByItsSquareAndTwoCamerasByTheirPair() {
        let box = UnitRect(x: 0.5, y: 0.5, w: 0.4, h: 0.3)
        let one = outlines(sharerBox(box), shape: .circle).last!.rect
        XCTAssertEqual(one.w * program.width, one.h * program.height, accuracy: 0.5)
        XCTAssertEqual(one.h, box.h, accuracy: 1e-9)
        let two = outlines(sharerBox(box), shape: .circle, count: 2).last!.rect
        let slots = CameraShapeRules.circleRects(in: ci(box), count: 2)
        let pair = slots[0].union(slots[1]), got = ci(two)
        for (x, y) in zip([got.minX, got.minY, got.width, got.height], [pair.minX, pair.minY, pair.width, pair.height]) { XCTAssertEqual(x, y, accuracy: 1e-6) }
    }

    func testACameraThatFillsTheFrameOrSitsAloneIsNotShaped() {
        XCTAssertEqual(outlines(.myStage, shape: .cutout).map(\.rect), [UnitRect(x: 0, y: 0, w: 1, h: 1)])
        // A box that overlaps nothing behind it stays the standard rectangle.
        let apart = ShotDesign(id: "custom-a", name: "A", boxes: [
            ShotBox(role: .share, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5)),
            ShotBox(role: .myCamera, rect: UnitRect(x: 0.6, y: 0.6, w: 0.3, h: 0.3)),
        ])
        XCTAssertEqual(outlines(Shot(apart), shape: .circle).last?.rect, UnitRect(x: 0.6, y: 0.6, w: 0.3, h: 0.3))
    }

    func testRoundedShapeIsTheBox() {
        let box = UnitRect(x: 0.6, y: 0.74, w: 0.25, h: 0.22)
        XCTAssertEqual(outlines(sharerBox(box), shape: .rounded).last?.rect, box)
    }

    // MARK: The edit changes the same thing (one truth)

    func testEditingAMenuCornerShotSavesWhatIsOnAirAndTheOverrideGoes() {
        let onAir = Shot(shareCamera()).movingCorner(to: .topLeft, widthFraction: 0.3)
        let moved = UnitRect(x: 0.1, y: 0.1, w: 0.25, h: 0.25)
        let saved = MeetingArrangeRules.library(lib, afterMoving: "shareCamera-2", to: moved, in: onAir.design)
        XCTAssertEqual(saved.design(ShotBuiltIns.shareCameraID)?.boxes[1].rect, moved)
        // The program then follows the library, cast kept; nothing is overridden, so the outlines are the saved boxes.
        let after = StudioSwitchRules.shotAfterReplacing(live: onAir, in: saved)
        XCTAssertEqual(after.design, saved.design(ShotBuiltIns.shareCameraID))
        assertSame(after)
        XCTAssertEqual(outlines(after).last?.rect, moved)
    }

    func testEditingAnotherBoxKeepsTheCornerYouSee() {
        let onAir = Shot(shareCamera()).movingCorner(to: .topLeft, widthFraction: 0.3)
        let saved = MeetingArrangeRules.library(lib, afterMoving: "shareCamera-1", to: UnitRect(x: 0, y: 0, w: 0.9, h: 0.9), in: onAir.design)
        let after = StudioSwitchRules.shotAfterReplacing(live: onAir, in: saved)
        XCTAssertEqual(outlines(after).last?.rect, ShotStandard.cornerRect(corner: .topLeft, widthFraction: 0.3),
                       "what was drawn is what is saved")
    }

    func testAClickThatMovesNothingChangesNothing() {
        let onAir = Shot(shareCamera()).movingCorner(to: .topLeft, widthFraction: 0.3)
        let same = outlines(onAir).last!.rect
        XCTAssertEqual(MeetingArrangeRules.library(lib, afterMoving: "shareCamera-2", to: same, in: onAir.design), lib)
    }

    // MARK: The menu's corner never overrides an edited scene (the cause of two boxes for one scene)

    func testATileOfAnEditedShareCameraKeepsTheScenesOwnBox() {
        var l = lib
        l.save(MeetingArrangeRules.applying(UnitRect(x: 0.5, y: 0.4, w: 0.3, h: 0.5), toBox: "shareCamera-2", in: shareCamera())!)
        let tiles = ShotTileRules.tiles(others: [PanelPerson(id: 10, name: "Ana")], owner: PanelPerson(id: SpeakerDwell.owner, name: "Me"),
                                        share: .init(sharerID: 10), recentSpeakers: [], live: .myStage, corner: .topLeft,
                                        widthFraction: 0.4, library: l)
        let share = tiles.first { $0.label.hasPrefix("Share +") }!
        XCTAssertEqual(share.shot.design.boxes[1].rect, UnitRect(x: 0.5, y: 0.4, w: 0.3, h: 0.5))
        // Unedited: the chosen corner still applies.
        let plain = ShotTileRules.tiles(others: [PanelPerson(id: 10, name: "Ana")], owner: PanelPerson(id: SpeakerDwell.owner, name: "Me"),
                                        share: .init(sharerID: 10), recentSpeakers: [], live: .myStage, corner: .topLeft, widthFraction: 0.4)
        XCTAssertEqual(plain.first { $0.label.hasPrefix("Share +") }!.shot.design.boxes[1].rect,
                       ShotStandard.cornerRect(corner: .topLeft, widthFraction: 0.4))
    }
}
