import CoreGraphics
import XCTest

/// Direct manipulation in the editor's viewer (docs/specs/editor-redesign.md R67 to R76).
final class ViewerDirectRulesTests: XCTestCase {
    private let canvas = CGSize(width: 1920, height: 1080)
    private let whole = NormRect(x: 0, y: 0, width: 1, height: 1)

    private func near(_ a: CGRect, _ b: CGRect, _ accuracy: CGFloat = 0.001, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: accuracy, file: file, line: line)
    }

    // MARK: The picture in the viewer (R67)

    // Spec: editor-redesign R67
    func testThePictureIsCentredAndLetterboxedOrPillarboxed() {
        // A 16:9 picture in a viewer that is taller than 16:9: bars above and below.
        let tall = ViewerSpace(container: CGSize(width: 800, height: 600), shown: canvas)
        near(tall.picture, CGRect(x: 0, y: 75, width: 800, height: 450))
        // In a viewer wider than 16:9: bars at the sides.
        let wide = ViewerSpace(container: CGSize(width: 1200, height: 450), shown: canvas)
        near(wide.picture, CGRect(x: 200, y: 0, width: 800, height: 450))
        // The bars are not the picture.
        XCTAssertFalse(tall.contains(CGPoint(x: 400, y: 40)))
        XCTAssertTrue(tall.contains(CGPoint(x: 400, y: 300)))
        XCTAssertFalse(wide.contains(CGPoint(x: 50, y: 200)))
    }

    // Spec: editor-redesign R67
    func testViewerPointsMapToTheCanvasAtSeveralViewerSizes() {
        for container in [CGSize(width: 800, height: 600), CGSize(width: 1200, height: 450), CGSize(width: 480, height: 270),
                          CGSize(width: 2000, height: 1300), CGSize(width: 300, height: 900)] {
            let space = ViewerSpace(container: container, shown: canvas)
            // Corners and centre of the picture are the corners and centre of the canvas.
            let tl = space.canvasPoint(CGPoint(x: space.picture.minX, y: space.picture.minY))
            let br = space.canvasPoint(CGPoint(x: space.picture.maxX, y: space.picture.maxY))
            let mid = space.canvasPoint(CGPoint(x: space.picture.midX, y: space.picture.midY))
            XCTAssertEqual(tl.x, 0, accuracy: 1e-9); XCTAssertEqual(tl.y, 0, accuracy: 1e-9)
            XCTAssertEqual(br.x, 1, accuracy: 1e-9); XCTAssertEqual(br.y, 1, accuracy: 1e-9)
            XCTAssertEqual(mid.x, 0.5, accuracy: 1e-9); XCTAssertEqual(mid.y, 0.5, accuracy: 1e-9)
            // A camera at 3/4 across and 1/2 down comes back to the same place.
            let rect = NormRect(x: 0.715, y: 0.513, width: 0.24, height: 0.427)
            let back = space.canvasRect(space.viewerRect(rect))
            XCTAssertEqual(back.x, rect.x, accuracy: 1e-9)
            XCTAssertEqual(back.y, rect.y, accuracy: 1e-9)
            XCTAssertEqual(back.width, rect.width, accuracy: 1e-9)
            XCTAssertEqual(back.height, rect.height, accuracy: 1e-9)
            // The aspect of a camera is the same in viewer points as in canvas pixels (uniform scale).
            let v = space.viewerRect(NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2 * 1920 / 1080))
            XCTAssertEqual(v.width / v.height, 1, accuracy: 1e-9)
        }
    }

    // Spec: editor-redesign R67
    func testACropShowsOnlyThePartItKeepsAndMapsBackToTheWholeCanvas() {
        // The crop keeps the right half of the canvas (960 x 1080, shown 8:9) in a 600 x 600 viewer.
        let crop = NormRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let space = ViewerSpace(container: CGSize(width: 600, height: 600), shown: CGSize(width: 960, height: 1080), crop: crop)
        near(space.picture, CGRect(x: 600 * (1 - 8.0 / 9) / 2, y: 0, width: 600 * 8.0 / 9, height: 600), 0.01)
        // The picture's left edge is the middle of the canvas, its right edge the canvas's right edge.
        XCTAssertEqual(space.canvasPoint(CGPoint(x: space.picture.minX, y: 300)).x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(space.canvasPoint(CGPoint(x: space.picture.maxX, y: 300)).x, 1, accuracy: 1e-9)
        // A camera in the cropped half lands inside the picture; one in the dropped half lies left of it.
        let inside = space.viewerRect(NormRect(x: 0.7, y: 0.5, width: 0.2, height: 0.2))
        XCTAssertTrue(space.picture.contains(inside))
        let dropped = space.viewerRect(NormRect(x: 0.1, y: 0.5, width: 0.2, height: 0.2))
        XCTAssertLessThan(dropped.maxX, space.picture.minX)
        // The whole canvas is bigger than the picture, twice as wide.
        XCTAssertEqual(space.canvasInViewer.width, space.picture.width * 2, accuracy: 1e-6)
        // Round trip with a crop at another viewer size too.
        let other = ViewerSpace(container: CGSize(width: 1000, height: 400), shown: CGSize(width: 960, height: 1080), crop: crop)
        let r = NormRect(x: 0.6, y: 0.2, width: 0.3, height: 0.4)
        let back = other.canvasRect(other.viewerRect(r))
        XCTAssertEqual(back.x, r.x, accuracy: 1e-9)
        XCTAssertEqual(back.height, r.height, accuracy: 1e-9)
    }

    // Spec: editor-redesign R67
    func testABoxDrawnOnACroppedPictureIsARegionOfTheCanvas() {
        let crop = NormRect(x: 0.25, y: 0.1, width: 0.5, height: 0.8)
        let region = ViewerSpace.region(fromShown: CGRect(x: 0.5, y: 0.5, width: 0.25, height: 0.25), crop: crop)
        XCTAssertEqual(region.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(region.y, 0.5, accuracy: 1e-9)
        XCTAssertEqual(region.width, 0.125, accuracy: 1e-9)
        XCTAssertEqual(region.height, 0.2, accuracy: 1e-9)
        let plain = ViewerSpace.region(fromShown: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4), crop: nil)
        XCTAssertEqual(plain, NormRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
    }

    // Spec: editor-redesign R67
    func testAnEmptyViewerMapsNothing() {
        let space = ViewerSpace(container: .zero, shown: canvas)
        XCTAssertTrue(space.isEmpty)
        XCTAssertFalse(space.contains(.zero))
        XCTAssertEqual(space.canvasRect(CGRect(x: 1, y: 1, width: 5, height: 5)).width, 0)
    }

    // MARK: The camera (R68)

    /// The recorded layout of a moment: the screen filling the picture and the camera in the corner (program space).
    private func layout(shape: String = "circle", camera: Bool = true, screen: Bool = true) -> ProgramLayoutSnapshot {
        var boxes: [ProgramLayoutSnapshot.Box] = []
        if screen {
            boxes.append(.init(role: "share", sources: ["ownerScreen"], rect: LayerRect(x: 0, y: 0, width: 1920, height: 1080),
                               radius: 0, border: false, fit: "fit", nameChip: false))
        }
        if camera {
            boxes.append(.init(role: "mainCamera", sources: ["camera1"], rect: LayerRect(x: 1400, y: 560, width: 460, height: 460),
                               radius: 0, border: false, fit: "fill", nameChip: false))
        }
        return ProgramLayoutSnapshot(shot: "Record", cameraShape: shape, chatOn: false, reactionsOn: false, boxes: boxes)
    }

    // Spec: editor-redesign R68
    func testTheViewerKnowsTheCameraFromTheResolvedLayout() {
        let info = CameraViewerInfo.make(layout: layout())
        XCTAssertNotNil(info)
        XCTAssertEqual(info!.aspect, 1, accuracy: 1e-9)
        XCTAssertFalse(info!.cutout)
        XCTAssertEqual(info!.bounds, whole)
        XCTAssertEqual(info!.rect.x, 1400.0 / 1920, accuracy: 1e-9)
        XCTAssertNil(CameraViewerInfo.make(layout: layout(camera: false)), "a hidden camera has no box")
        XCTAssertTrue(CameraViewerInfo.make(layout: layout(shape: "cutout"))!.cutout)
        // Spec: studio-recording R148.10. With no screen of yours in the layout the whole picture is its room.
        XCTAssertEqual(CameraViewerInfo.make(layout: layout(screen: false))?.bounds, whole)
    }

    private let bounds = CGRect(x: 0, y: 0, width: 800, height: 450)

    // Spec: editor-redesign R68
    func testMovingKeepsTheCameraInsideTheScreen() {
        let r = CGRect(x: 600, y: 300, width: 100, height: 100)
        near(CameraDrag.moved(r, by: CGSize(width: 40, height: -20), cutout: false, within: bounds), CGRect(x: 640, y: 280, width: 100, height: 100))
        near(CameraDrag.moved(r, by: CGSize(width: 500, height: 500), cutout: false, within: bounds), CGRect(x: 700, y: 350, width: 100, height: 100))
        near(CameraDrag.moved(r, by: CGSize(width: -900, height: -900), cutout: false, within: bounds), CGRect(x: 0, y: 0, width: 100, height: 100))
        // A Cutout stands on the bottom edge: sideways only.
        let c = CGRect(x: 600, y: 250, width: 100, height: 200)
        near(CameraDrag.moved(c, by: CGSize(width: -50, height: -80), cutout: true, within: bounds), CGRect(x: 550, y: 250, width: 100, height: 200))
    }

    // Spec: editor-redesign R68
    func testResizingKeepsTheAspectAndTheOppositeCorner() {
        let space = ViewerSpace(container: CGSize(width: 800, height: 450), shown: canvas)
        let r = CGRect(x: 600, y: 250, width: 100, height: 100)
        let range = CameraDrag.widthRange(space: space, aspect: 1, cutout: false, bounds: bounds)
        let grown = CameraDrag.resized(r, corner: .topLeft, by: CGSize(width: -30, height: -30), aspect: 1, cutout: false,
                                       widthRange: range, within: bounds)
        XCTAssertEqual(grown.width, grown.height, accuracy: 1e-9, "a circle keeps 1:1")
        XCTAssertEqual(grown.maxX, r.maxX, accuracy: 1e-9)
        XCTAssertEqual(grown.maxY, r.maxY, accuracy: 1e-9)
        XCTAssertEqual(grown.width, 130, accuracy: 1e-9)
        let br = CameraDrag.resized(r, corner: .bottomRight, by: CGSize(width: 20, height: 20), aspect: 1, cutout: false,
                                    widthRange: range, within: bounds)
        XCTAssertEqual(br.minX, r.minX, accuracy: 1e-9)
        XCTAssertEqual(br.minY, r.minY, accuracy: 1e-9)
        XCTAssertEqual(br.width, 120, accuracy: 1e-9)
        // 16:9 camera keeps its aspect.
        let wide = CGRect(x: 100, y: 100, width: 160, height: 90)
        let w2 = CameraDrag.resized(wide, corner: .bottomRight, by: CGSize(width: 40, height: 0), aspect: 16.0 / 9, cutout: false,
                                    widthRange: CameraDrag.widthRange(space: space, aspect: 16.0 / 9, cutout: false, bounds: bounds),
                                    within: bounds)
        XCTAssertEqual(w2.width / w2.height, 16.0 / 9, accuracy: 1e-9)
    }

    // Spec: editor-redesign R68
    func testResizingStopsAtTheShapesLimitsAndTheEdgeOfTheScreen() {
        let space = ViewerSpace(container: CGSize(width: 800, height: 450), shown: canvas)
        let range = CameraDrag.widthRange(space: space, aspect: 1, cutout: false, bounds: bounds)
        XCTAssertEqual(range.lowerBound, 0.08 * 800, accuracy: 1e-9)
        XCTAssertEqual(range.upperBound, 0.6 * 800 > 450 ? 450 : 0.6 * 800, accuracy: 1e-9, "no taller than the screen")
        let r = CGRect(x: 600, y: 250, width: 100, height: 100)
        let tiny = CameraDrag.resized(r, corner: .topLeft, by: CGSize(width: 500, height: 500), aspect: 1, cutout: false,
                                      widthRange: range, within: bounds)
        XCTAssertEqual(tiny.width, range.lowerBound, accuracy: 1e-9)
        // Growing from the bottom-right corner cannot pass the right or bottom edge.
        let edge = CameraDrag.resized(r, corner: .bottomRight, by: CGSize(width: 900, height: 900), aspect: 1, cutout: false,
                                      widthRange: range, within: bounds)
        XCTAssertLessThanOrEqual(edge.maxX, bounds.maxX + 1e-9)
        XCTAssertLessThanOrEqual(edge.maxY, bounds.maxY + 1e-9)
        XCTAssertEqual(edge.minX, r.minX, accuracy: 1e-9)
    }

    // Spec: editor-redesign R68
    func testACutoutIsSizedByItsHeightWithItsBottomPinned() {
        let space = ViewerSpace(container: CGSize(width: 800, height: 450), shown: canvas)
        let a = 0.6
        let range = CameraDrag.widthRange(space: space, aspect: a, cutout: true, bounds: bounds)
        XCTAssertEqual(CameraDrag.handles(cutout: true), [.topLeft, .topRight])
        XCTAssertEqual(CameraDrag.handles(cutout: false).count, 4)
        let c = CGRect(x: 600, y: 250, width: 120, height: 200)
        let up = CameraDrag.resized(c, corner: .topRight, by: CGSize(width: 0, height: -40), aspect: a, cutout: true,
                                    widthRange: range, within: bounds)
        XCTAssertEqual(up.maxY, c.maxY, accuracy: 1e-9)
        XCTAssertEqual(up.minX, c.minX, accuracy: 1e-9)
        XCTAssertEqual(up.height, 240, accuracy: 1e-9)
        XCTAssertEqual(up.width / up.height, a, accuracy: 1e-9)
    }

    // MARK: Snapping (R69)

    private let margin = CGSize(width: 36, height: 27)   // 4.5 % and 6 % of 800 x 450

    // Spec: editor-redesign R69
    func testTheLayoutsSpotsAreItsFourCornersInsetByItsMargin() {
        let spots = CameraDrag.spots(size: CGSize(width: 100, height: 100), bounds: bounds, margin: margin, cutout: false)
        XCTAssertEqual(spots.map(\.name), ["Top left", "Top right", "Bottom left", "Bottom right"])
        near(spots[1].rect, CGRect(x: 800 - 36 - 100, y: 27, width: 100, height: 100))
        near(spots[2].rect, CGRect(x: 36, y: 450 - 27 - 100, width: 100, height: 100))
        let cut = CameraDrag.spots(size: CGSize(width: 100, height: 200), bounds: bounds, margin: margin, cutout: true)
        XCTAssertEqual(cut.map(\.name), ["Bottom left", "Bottom right"], "a Cutout has no top spots")
        near(cut[0].rect, CGRect(x: 36, y: 250, width: 100, height: 200))
    }

    // Spec: editor-redesign R69
    func testWithin12PointsTheCameraSnapsToACornerSpotWithGuides() {
        let r = CGRect(x: 800 - 36 - 100 - 8, y: 27 + 5, width: 100, height: 100)
        let s = CameraDrag.snap(r, bounds: bounds, margin: margin, cutout: false)
        XCTAssertEqual(s.spot, "Top right")
        near(s.rect, CGRect(x: 800 - 36 - 100, y: 27, width: 100, height: 100))
        XCTAssertEqual(Set(s.guides.map(\.vertical)), [true, false])
        XCTAssertTrue(s.guides.contains(SnapGuide(vertical: true, position: 800 - 36)))
        XCTAssertTrue(s.guides.contains(SnapGuide(vertical: false, position: 27)))
    }

    // Spec: editor-redesign R69
    func testBeyond12PointsNothingSnaps() {
        let r = CGRect(x: 800 - 36 - 100 - 13, y: 27 + 13, width: 100, height: 100)
        let s = CameraDrag.snap(r, bounds: bounds, margin: margin, cutout: false)
        XCTAssertNil(s.spot)
        XCTAssertTrue(s.guides.isEmpty)
        XCTAssertEqual(s.rect, r)
    }

    // Spec: editor-redesign R69
    func testOneAxisCanSnapToAMarginOnItsOwn() {
        // 4 points off the right margin, far from any top or bottom line: the side snaps, no corner.
        let r = CGRect(x: 800 - 36 - 100 - 4, y: 150, width: 100, height: 100)
        let s = CameraDrag.snap(r, bounds: bounds, margin: margin, cutout: false)
        XCTAssertNil(s.spot)
        XCTAssertEqual(s.rect.maxX, 800 - 36, accuracy: 1e-9)
        XCTAssertEqual(s.rect.minY, 150, accuracy: 1e-9)
        XCTAssertEqual(s.guides, [SnapGuide(vertical: true, position: 800 - 36)])
        // The middle of the screen is a line too.
        let m = CameraDrag.snap(CGRect(x: 400 - 50 + 6, y: 150, width: 100, height: 100), bounds: bounds, margin: margin, cutout: false)
        XCTAssertEqual(m.rect.midX, 400, accuracy: 1e-9)
    }

    // Spec: editor-redesign R69
    func testOptionTurnsSnappingOff() {
        let r = CGRect(x: 800 - 36 - 100 - 3, y: 27 + 2, width: 100, height: 100)
        let s = CameraDrag.snap(r, bounds: bounds, margin: margin, cutout: false, disabled: true)
        XCTAssertEqual(s, SnapResult(rect: r, spot: nil, guides: []))
    }

    // Spec: editor-redesign R69
    func testACutoutSnapsToTheBottomCornersBySideOnly() {
        let r = CGRect(x: 800 - 36 - 120 - 5, y: 250, width: 120, height: 200)
        let s = CameraDrag.snap(r, bounds: bounds, margin: margin, cutout: true)
        XCTAssertEqual(s.spot, "Bottom right")
        XCTAssertEqual(s.rect.maxX, 800 - 36, accuracy: 1e-9)
        XCTAssertEqual(s.rect.minY, 250, accuracy: 1e-9)
    }

    // MARK: Words (R75)

    // Spec: editor-redesign R75
    func testPositionIsNamedByThirds() {
        XCTAssertEqual(CameraWords.position(CGRect(x: 690, y: 20, width: 100, height: 100), in: bounds), "Top right")
        XCTAssertEqual(CameraWords.position(CGRect(x: 10, y: 330, width: 100, height: 100), in: bounds), "Bottom left")
        XCTAssertEqual(CameraWords.position(CGRect(x: 350, y: 175, width: 100, height: 100), in: bounds), "Centre")
        XCTAssertEqual(CameraWords.position(CGRect(x: 350, y: 20, width: 100, height: 100), in: bounds), "Top")
        XCTAssertEqual(CameraWords.dragLabel(position: "Top right", widthFraction: 0.24, canvas: canvas), "Top right \u{00B7} 461 px")
        XCTAssertEqual(CameraWords.blurValue(NormRect(x: 0.1, y: 0.2, width: 0.5, height: 0.25)),
                       "50 percent wide, 25 percent high, 10 percent from the left, 20 percent from the top")
        let info = CameraViewerInfo.make(layout: layout())!
        XCTAssertTrue(CameraWords.cameraValue(info).hasSuffix("pixels wide"))
    }

    // MARK: Camera changes (R70, R71)

    private let a = NormRect(x: 0.7, y: 0.5, width: 0.24, height: 0.427)
    private let b = NormRect(x: 0.04, y: 0.07, width: 0.24, height: 0.427)
    private let c = NormRect(x: 0.4, y: 0.4, width: 0.2, height: 0.356)
    private let takeEnd = 100.0

    // Spec: editor-redesign R70
    func testAJumpIsOneKeyframeAndAGlideIsTwo() {
        let jump = CameraChanges.placing(b, at: 10, glide: false, from: a, in: LayerEditSet(), takeEnd: takeEnd)
        let jumpEdit = jump.set.edit(id: jump.id)!
        XCTAssertEqual(jumpEdit.kind, .cameraPlacement)
        XCTAssertEqual(jumpEdit.keyframes, [RectKeyframe(t: 10, rect: b)])
        XCTAssertEqual(jumpEdit.start, 10)
        XCTAssertEqual(jumpEdit.end, takeEnd)
        let glide = CameraChanges.placing(b, at: 10, glide: true, duration: 0.5, from: a, in: LayerEditSet(), takeEnd: takeEnd)
        let g = glide.set.edit(id: glide.id)!
        XCTAssertEqual(g.keyframes, [RectKeyframe(t: 10, rect: a), RectKeyframe(t: 10.5, rect: b)])
        let ch = CameraChanges.change(from: g)!
        XCTAssertTrue(ch.glide)
        XCTAssertEqual(ch.duration, 0.5, accuracy: 1e-9)
        XCTAssertEqual(ch.from, a)
        XCTAssertEqual(ch.rect, b)
    }

    // Spec: editor-redesign R70
    func testEachChangeEndsWhereTheNextBeginsAndTheLastAtTheEndOfTheTake() {
        var set = LayerEditSet()
        set = CameraChanges.placing(b, at: 30, glide: false, from: a, in: set, takeEnd: takeEnd).set
        set = CameraChanges.placing(c, at: 10, glide: false, from: a, in: set, takeEnd: takeEnd).set
        set = CameraChanges.placing(a, at: 60, glide: true, from: c, in: set, takeEnd: takeEnd).set
        let changes = CameraChanges.changes(in: set)
        XCTAssertEqual(changes.map(\.time), [10, 30, 60])
        XCTAssertEqual(changes.map(\.end), [30, 60, takeEnd])
        // The engine then shows the box of the change in force at each time.
        let at = { (t: Double) in set.active(at: t).first { $0.kind == .cameraPlacement }?.rect(at: t) }
        XCTAssertNil(at(5), "before the first diamond the camera is where it was recorded")
        XCTAssertEqual(at(12), c)
        XCTAssertEqual(at(45), b)
        XCTAssertEqual(at(99), a)
        XCTAssertEqual(set.active(at: 45).filter { $0.kind == .cameraPlacement }.count, 1, "never two at once")
    }

    // Spec: editor-redesign R70
    func testAGlideMovesSmoothlyFromTheOldBoxToTheNewOne() {
        let r = CameraChanges.placing(b, at: 10, glide: true, duration: 1, from: a, in: LayerEditSet(), takeEnd: takeEnd)
        let e = r.set.edit(id: r.id)!
        XCTAssertEqual(e.rect(at: 10), a)
        let mid = e.rect(at: 10.5)!
        XCTAssertEqual(mid.x, (a.x + b.x) / 2, accuracy: 1e-9, "smoothstep is half way at half time")
        XCTAssertEqual(e.rect(at: 11), b)
        XCTAssertEqual(e.rect(at: 50), b)
        let quarter = e.rect(at: 10.25)!
        XCTAssertGreaterThan(quarter.x, b.x)
        XCTAssertLessThan(quarter.x, a.x)
    }

    // Spec: editor-redesign R71
    func testANewChangeNearAnExistingOneReplacesItsBox() {
        let first = CameraChanges.placing(b, at: 10, glide: true, from: a, in: LayerEditSet(), takeEnd: takeEnd)
        let second = CameraChanges.placing(c, at: 10.05, glide: false, from: b, in: first.set, takeEnd: takeEnd)
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(CameraChanges.changes(in: second.set).count, 1)
        let ch = CameraChanges.changes(in: second.set)[0]
        XCTAssertEqual(ch.rect, c)
        XCTAssertTrue(ch.glide, "its Jump or Glide stays")
        XCTAssertEqual(ch.from, a, "and its starting box")
        let third = CameraChanges.placing(c, at: 12, glide: false, from: b, in: second.set, takeEnd: takeEnd)
        XCTAssertNotEqual(third.id, first.id)
        XCTAssertEqual(CameraChanges.changes(in: third.set).count, 2)
    }

    // Spec: editor-redesign R70
    func testStylingAChangeSwitchesJumpAndGlideAndClampsTheDuration() {
        let r = CameraChanges.placing(b, at: 10, glide: false, from: a, in: LayerEditSet(), takeEnd: takeEnd)
        let glide = CameraChanges.styled(id: r.id, glide: true, duration: 0.8, from: a, in: r.set, takeEnd: takeEnd)
        var ch = CameraChanges.changes(in: glide)[0]
        XCTAssertTrue(ch.glide)
        XCTAssertEqual(ch.duration, 0.8, accuracy: 1e-9)
        XCTAssertEqual(ch.from, a)
        let longer = CameraChanges.styled(id: r.id, glide: true, duration: 99, from: a, in: glide, takeEnd: takeEnd)
        ch = CameraChanges.changes(in: longer)[0]
        XCTAssertEqual(ch.duration, 5, accuracy: 1e-9)
        let shorter = CameraChanges.styled(id: r.id, glide: true, duration: 0, from: a, in: glide, takeEnd: takeEnd)
        XCTAssertEqual(CameraChanges.changes(in: shorter)[0].duration, 0.1, accuracy: 1e-9)
        let back = CameraChanges.styled(id: r.id, glide: false, duration: 0.8, from: a, in: glide, takeEnd: takeEnd)
        XCTAssertFalse(CameraChanges.changes(in: back)[0].glide)
        XCTAssertEqual(back.edit(id: r.id)?.keyframes.count, 1)
    }

    // Spec: editor-redesign R70
    func testRemovingAChangeLetsThePreviousOneRunOn() {
        var set = LayerEditSet()
        let one = CameraChanges.placing(b, at: 10, glide: false, from: a, in: set, takeEnd: takeEnd)
        set = one.set
        let two = CameraChanges.placing(c, at: 40, glide: false, from: b, in: set, takeEnd: takeEnd)
        XCTAssertEqual(CameraChanges.changes(in: two.set)[0].end, 40)
        let after = CameraChanges.removing(id: two.id, from: two.set, takeEnd: takeEnd)
        XCTAssertEqual(CameraChanges.changes(in: after).map(\.end), [takeEnd])
        XCTAssertTrue(CameraChanges.removing(id: one.id, from: after, takeEnd: takeEnd).isEmpty)
    }

    // Spec: editor-redesign R70
    func testOtherEditsStayUntouchedAndInOrder() {
        var set = LayerEditSet()
        let hide = LayerEdit.hideCamera(start: 20, end: 25)
        set.add(hide)
        let r = CameraChanges.placing(b, at: 10, glide: false, from: a, in: set, takeEnd: takeEnd)
        XCTAssertEqual(r.set.edits.first, hide)
        XCTAssertEqual(r.set.edits.count, 2)
    }

    // Spec: editor-redesign R70
    func testTheFileRoundTripsAChange() throws {
        let r = CameraChanges.placing(b, at: 10, glide: true, duration: 0.7, from: a, in: LayerEditSet(), takeEnd: takeEnd)
        var arrangement = TakeArrangement()
        arrangement.edits = r.set
        let back = try XCTUnwrap(TakeArrangementStore.decode(try JSONEncoder().encode(arrangement)))
        XCTAssertEqual(CameraChanges.changes(in: back.edits), CameraChanges.changes(in: r.set))
    }

    // Spec: editor-redesign R72
    func testChangesHaveWordsForTheLaneAndTheInspector() {
        let r = CameraChanges.placing(b, at: 14, glide: true, duration: 0.4, from: a, in: LayerEditSet(), takeEnd: takeEnd)
        let ch = CameraChanges.changes(in: r.set)[0]
        XCTAssertEqual(CameraChanges.style(ch), "Glide, 0.4 s")
        XCTAssertEqual(CameraChanges.laneCount(1), "1 camera move")
        XCTAssertEqual(CameraChanges.laneCount(3), "3 camera moves")
        XCTAssertEqual(CameraChanges.spanLine(ch, takeEnd: takeEnd, videoStart: 0, clock: { "t\(Int($0))" }),
                       "From t14 until the end of the video")
        let two = CameraChanges.placing(c, at: 40, glide: false, from: b, in: r.set, takeEnd: takeEnd)
        XCTAssertEqual(CameraChanges.spanLine(CameraChanges.changes(in: two.set)[0], takeEnd: takeEnd, videoStart: 0, clock: { "t\(Int($0))" }),
                       "From t14 until the next change")
        XCTAssertEqual(LayerBlocks.laneWords(.camera, blocks: [], cameraMoves: 2), "Camera lane, 2 camera moves")
        XCTAssertEqual(LayerBlocks.laneWords(.screen, blocks: [], cameraMoves: 2), "Screen lane, no edits")
        XCTAssertEqual(CameraChanges.inForce(at: 20, in: two.set)?.time, 14)
        XCTAssertNil(CameraChanges.inForce(at: 5, in: two.set))
    }

    // Spec: editor-redesign R72
    func testACameraMoveIsADiamondNotABlock() {
        let r = CameraChanges.placing(b, at: 14, glide: false, from: a, in: LayerEditSet(), takeEnd: takeEnd)
        var set = r.set
        set.add(.hideCamera(start: 1, end: 3))
        let blocks = LayerBlocks.blocks(from: set, videoStart: 0, cuts: [], trimStart: 0, trimEnd: 100)
        XCTAssertEqual(blocks.map(\.label), ["Hidden"])
    }

    // MARK: Place tiles and the size slider (R72)

    // Spec: editor-redesign R72
    func testPlaceTilesPutTheCameraOnTheLayoutsSpots() throws {
        let info = try XCTUnwrap(CameraViewerInfo.make(layout: layout()))
        let tl = try XCTUnwrap(CameraPlace.rect(spot: "Top left", for: info))
        let br = try XCTUnwrap(CameraPlace.rect(spot: "Bottom right", for: info))
        XCTAssertEqual(tl.width, info.rect.width, accuracy: 1e-9, "the size stays")
        XCTAssertEqual(tl.x, info.marginX, accuracy: 1e-9)
        XCTAssertEqual(br.x + br.width, 1 - info.marginX, accuracy: 1e-9)
        XCTAssertEqual(br.y + br.height, 1 - info.marginY, accuracy: 1e-9)
        XCTAssertNil(CameraPlace.rect(spot: "Nowhere", for: info))
    }

    // Spec: editor-redesign R72
    func testTheSizeSliderResizesAboutTheCentreInsideTheScreen() throws {
        let info = try XCTUnwrap(CameraViewerInfo.make(layout: layout()))
        let bigger = CameraPlace.resized(info, widthFraction: 0.3)
        XCTAssertEqual(bigger.width, 0.3, accuracy: 1e-9)
        XCTAssertEqual(bigger.width * 1920, bigger.height * 1080, accuracy: 1e-6, "a circle stays square in pixels")
        XCTAssertLessThanOrEqual(bigger.x + bigger.width, 1 + 1e-9)
        XCTAssertLessThanOrEqual(bigger.y + bigger.height, 1 + 1e-9)
        XCTAssertEqual(CameraPlace.resized(info, widthFraction: 5).width, 0.6, accuracy: 1e-9, "never past the shape's limit")
        XCTAssertEqual(CameraPlace.sizeRange(info), 0.08...0.6)
    }

    // MARK: The blur box (R73)

    private let area = CGRect(x: 0, y: 0, width: 800, height: 450)

    // Spec: editor-redesign R73
    func testTheBlurBoxHasEightHandles() {
        XCTAssertEqual(BlurHandle.allCases.count, 8)
        let r = CGRect(x: 100, y: 100, width: 200, height: 100)
        XCTAssertEqual(BlurBoxDrag.position(of: .topLeft, in: r), CGPoint(x: 100, y: 100))
        XCTAssertEqual(BlurBoxDrag.position(of: .right, in: r), CGPoint(x: 300, y: 150))
        XCTAssertEqual(BlurBoxDrag.position(of: .bottom, in: r), CGPoint(x: 200, y: 200))
        XCTAssertEqual(Set(BlurHandle.allCases.map { BlurBoxDrag.position(of: $0, in: r) }).count, 8)
    }

    // Spec: editor-redesign R73
    func testTheBlurBoxMovesAndStaysOnTheCanvas() {
        let r = CGRect(x: 100, y: 100, width: 200, height: 100)
        near(BlurBoxDrag.moved(r, by: CGSize(width: 30, height: -20), within: area), CGRect(x: 130, y: 80, width: 200, height: 100))
        near(BlurBoxDrag.moved(r, by: CGSize(width: 1000, height: 1000), within: area), CGRect(x: 600, y: 350, width: 200, height: 100))
    }

    // Spec: editor-redesign R73
    func testEachHandleMovesOnlyItsOwnEdges() {
        let r = CGRect(x: 100, y: 100, width: 200, height: 100)
        near(BlurBoxDrag.resized(r, handle: .right, by: CGSize(width: 50, height: 99), within: area), CGRect(x: 100, y: 100, width: 250, height: 100))
        near(BlurBoxDrag.resized(r, handle: .top, by: CGSize(width: 99, height: -30), within: area), CGRect(x: 100, y: 70, width: 200, height: 130))
        near(BlurBoxDrag.resized(r, handle: .topLeft, by: CGSize(width: -20, height: -10), within: area), CGRect(x: 80, y: 90, width: 220, height: 110))
        near(BlurBoxDrag.resized(r, handle: .bottomRight, by: CGSize(width: 10, height: 20), within: area), CGRect(x: 100, y: 100, width: 210, height: 120))
        near(BlurBoxDrag.resized(r, handle: .left, by: CGSize(width: 40, height: 0), within: area), CGRect(x: 140, y: 100, width: 160, height: 100))
    }

    // Spec: editor-redesign R73
    func testTheBlurBoxCannotFlipOrLeaveTheCanvas() {
        let r = CGRect(x: 100, y: 100, width: 200, height: 100)
        let flipped = BlurBoxDrag.resized(r, handle: .right, by: CGSize(width: -500, height: 0), within: area)
        XCTAssertEqual(flipped.width, BlurBoxDrag.minSide, accuracy: 1e-9)
        XCTAssertEqual(flipped.minX, 100, accuracy: 1e-9)
        let out = BlurBoxDrag.resized(r, handle: .topLeft, by: CGSize(width: -500, height: -500), within: area)
        XCTAssertEqual(out.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(out.minY, 0, accuracy: 1e-9)
        XCTAssertEqual(out.maxX, 300, accuracy: 1e-9)
        let out2 = BlurBoxDrag.resized(r, handle: .bottomRight, by: CGSize(width: 5000, height: 5000), within: area)
        XCTAssertEqual(out2.maxX, 800, accuracy: 1e-9)
        XCTAssertEqual(out2.maxY, 450, accuracy: 1e-9)
    }

    // Spec: editor-redesign R73
    func testABlurBoxDragInACroppedViewerLandsInCanvasFractions() {
        let crop = NormRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let space = ViewerSpace(container: CGSize(width: 600, height: 600), shown: CGSize(width: 960, height: 1080), crop: crop)
        let region = NormRect(x: 0.6, y: 0.2, width: 0.2, height: 0.3)
        let rect = space.viewerRect(region)
        let dragged = BlurBoxDrag.moved(rect, by: CGSize(width: 20, height: 0), within: space.canvasInViewer)
        let back = space.canvasRect(dragged)
        XCTAssertEqual(back.x, 0.6 + 20 / Double(space.pointsPerCanvasWidth), accuracy: 1e-9)
        XCTAssertEqual(back.width, 0.2, accuracy: 1e-9)
        XCTAssertEqual(back.y, 0.2, accuracy: 1e-9)
    }

    // MARK: The keyboard (R74)

    // Spec: editor-redesign R74
    func testANudgeIsOnePointOrTenWithShiftInTheViewer() {
        let space = ViewerSpace(container: CGSize(width: 960, height: 540), shown: canvas)   // 0.5 viewer point per canvas pixel
        let r = NormRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2)
        let small = ViewerNudge.moved(r, dx: 1, dy: 0, big: false, space: space, bounds: whole)
        XCTAssertEqual(small.x - r.x, 1 / 960.0, accuracy: 1e-9)
        let big = ViewerNudge.moved(r, dx: 0, dy: -1, big: true, space: space, bounds: whole)
        XCTAssertEqual(r.y - big.y, 10 / 540.0, accuracy: 1e-9)
        XCTAssertEqual(big.width, r.width, accuracy: 1e-9, "a nudge never resizes")
    }

    // Spec: editor-redesign R74
    func testANudgeStopsAtTheBoundsAndACutoutDoesNotMoveVertically() {
        let space = ViewerSpace(container: CGSize(width: 960, height: 540), shown: canvas)
        let edge = NormRect(x: 0.8, y: 0.5, width: 0.2, height: 0.2)
        XCTAssertEqual(ViewerNudge.moved(edge, dx: 1, dy: 0, big: true, space: space, bounds: whole).x, 0.8, accuracy: 1e-9)
        let cut = NormRect(x: 0.5, y: 0.4, width: 0.2, height: 0.6)
        let moved = ViewerNudge.moved(cut, dx: 0, dy: -1, big: true, space: space, bounds: whole, cutout: true)
        XCTAssertEqual(moved.y, cut.y, accuracy: 1e-9)
    }
}
