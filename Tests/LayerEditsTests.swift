import CoreGraphics
import XCTest

/// Stage 3 of the recording layers: per-layer edits (docs/specs/editor-layers.md R10 to R17). No codec, no picture.
final class LayerEditsTests: XCTestCase {
    private let canvas = CGSize(width: 1920, height: 1080)

    // MARK: Helpers

    /// A recorded scene: a bubble on a shared screen. `alpha` is what the camera layer's alpha holds.
    private func scene(shape: WebcamShape = .circle, background: CameraBackground = .normal, alpha: String? = nil,
                       showsContent: Bool = true, showsCamera: Bool = true, removal: BackgroundRemoval = .automatic) -> LayerScene {
        var layout = StageLayout()
        layout.shape = shape
        layout.showsContent = showsContent
        layout.showsCamera = showsCamera
        var s = StageScene()
        s.layout = layout
        s.background = background
        s.removal = removal
        var out = LayerScene(scene: s, contentRect: CGRect(origin: .zero, size: canvas),
                             cameraRect: CGRect(x: 1400, y: 560, width: 460, height: 460),
                             screenSize: CGSize(width: 1920, height: 1080), cameraSize: CGSize(width: 1280, height: 720),
                             whiteboardMode: false, marksPresent: false, canvas: canvas)
        if let alpha { out.alpha = alpha }
        return out
    }

    private func overrides(_ edits: [LayerEdit]) -> LayerOverrides { LayerOverrides(edits: edits, canvas: canvas) }

    private let box = NormRect(x: 0.715, y: 0.513, width: 0.24, height: 0.427)

    // MARK: Normalized rects (R10.2)

    func testNormalizedRectMathToTheCanvas() {
        // Spec: editor-layers R10.2
        let r = NormRect(x: 0.5, y: 0.25, width: 0.25, height: 0.5)
        XCTAssertEqual(r.rect(in: canvas), CGRect(x: 960, y: 270, width: 480, height: 540))
        let back = NormRect(CGRect(x: 960, y: 270, width: 480, height: 540), in: canvas)
        XCTAssertEqual(back, r)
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

    func testResolutionAtTheBoundaries() {
        // Spec: editor-layers R10.3, R11.1
        let o = overrides([.hideCamera(start: 2, end: 4)])
        let s = scene()
        XCTAssertTrue(o.resolve(s, at: 1.99).scene.showsCamera)
        XCTAssertFalse(o.resolve(s, at: 2).scene.showsCamera)
        XCTAssertFalse(o.resolve(s, at: 3.99).scene.showsCamera)
        XCTAssertTrue(o.resolve(s, at: 4).scene.showsCamera)
    }

    func testNoActiveEditLeavesTheSceneUntouched() {
        // Spec: editor-layers R11.1
        let s = scene(background: .blur)
        XCTAssertEqual(overrides([.shape(.square, start: 5, end: 6)]).resolve(s, at: 1), LayerResolved(scene: s))
        XCTAssertEqual(LayerOverrides.none.resolve(s, at: 1), LayerResolved(scene: s))
    }

    // MARK: Order: later wins (R11.2)

    func testALaterEditOfTheSameKindWinsWhereTheyOverlap() {
        // Spec: editor-layers R11.2
        let s = scene()
        let o = overrides([.shape(.square, start: 0, end: 10), .shape(.roundedRectangle, start: 4, end: 6)])
        XCTAssertEqual(o.resolve(s, at: 2).scene.shape, "square")
        XCTAssertEqual(o.resolve(s, at: 5).scene.shape, "roundedRectangle")
        XCTAssertEqual(o.resolve(s, at: 7).scene.shape, "square")
    }

    func testTheListOrderDecidesNotTheStartTime() {
        // Spec: editor-layers R11.2: the earlier-starting edit is last in the list, so it wins.
        let o = overrides([.shape(.roundedRectangle, start: 4, end: 6), .shape(.square, start: 0, end: 10)])
        XCTAssertEqual(o.resolve(scene(), at: 5).scene.shape, "square")
    }

    func testADisabledLaterEditDoesNotWin() {
        // Spec: editor-layers R10.3, R11.2
        var later = LayerEdit.shape(.roundedRectangle, start: 0, end: 10)
        later.enabled = false
        XCTAssertEqual(overrides([.shape(.square, start: 0, end: 10), later]).resolve(scene(), at: 5).scene.shape, "square")
    }

    func testBringToFrontMakesAnEditWin() {
        // Spec: editor-layers R11.2
        let a = LayerEdit.shape(.square, start: 0, end: 10), b = LayerEdit.shape(.roundedRectangle, start: 0, end: 10)
        var set = LayerEditSet(edits: [a, b])
        XCTAssertEqual(set.overrides(canvas: canvas).resolve(scene(), at: 1).scene.shape, "roundedRectangle")
        set.bringToFront(id: a.id)
        XCTAssertEqual(set.overrides(canvas: canvas).resolve(scene(), at: 1).scene.shape, "square")
    }

    func testDifferentKindsDoNotConflict() {
        // Spec: editor-layers R11.2
        let o = overrides([.shape(.square, start: 0, end: 10),
                           .placement(NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), start: 0, end: 10)])
        let r = o.resolve(scene(), at: 5).scene
        XCTAssertEqual(r.shape, "square")
        XCTAssertEqual(r.presenceBox.widthFraction, 0.2, accuracy: 1e-9)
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
        // No stops: the edit changes nothing.
        let s = scene()
        XCTAssertEqual(overrides([.placement([], start: 0, end: 5)]).resolve(s, at: 1).scene, s)
    }

    // MARK: Camera placement (R11.4)

    func testPlacementBecomesAPresenceBoxThatTheRendererDrawsAtThatRect() {
        // Spec: editor-layers R11.4: a circle (aspect 1): the rect's width sets the size, its centre the place.
        let w = 0.3
        let h = w * 1920 / 1080
        let rect = NormRect(x: 0.1, y: 0.2, width: w, height: h)
        let r = overrides([.placement(rect, start: 0, end: 5)]).resolve(scene(), at: 1).scene
        XCTAssertEqual(r.presenceBox.widthFraction, 0.3, accuracy: 1e-9)
        // The renderer's own rect for this box (a circle is square: height = width in pixels).
        let drawn = try! XCTUnwrap(LayerEditSupport.cameraRect(scene: r, screenSize: CGSize(width: 1920, height: 1080), canvas: canvas))
        let px = drawn.rect(in: canvas)
        XCTAssertEqual(px.width, 576, accuracy: 1)            // 0.3 of 1920
        XCTAssertEqual(px.midX, rect.midX * 1920, accuracy: 1.5)
        XCTAssertEqual(px.midY, rect.midY * 1080, accuracy: 1.5)
    }

    func testRecordedBoxRoundTripsThroughARect() {
        // Spec: editor-layers R10.2, R11.4
        let s = scene()
        let screen = CGSize(width: 1920, height: 1080)
        let rect = try! XCTUnwrap(LayerEditSupport.cameraRect(scene: s, screenSize: screen, canvas: canvas))
        let again = overrides([.placement(rect, start: 0, end: 5)]).resolve(s, at: 1).scene
        XCTAssertEqual(again.presenceBox.widthFraction, s.presenceBox.widthFraction, accuracy: 1e-3)
        XCTAssertEqual(again.presenceBox.rightInset, s.presenceBox.rightInset, accuracy: 2e-3)
        XCTAssertEqual(again.presenceBox.bottomInset, s.presenceBox.bottomInset, accuracy: 2e-3)
    }

    func testCutoutPlacementSetsHeightAndRightInsetAndStaysOnTheBottom() {
        // Spec: editor-layers R11.4
        let s = scene(shape: .cutout, alpha: "cutout")
        let r = overrides([.placement(NormRect(x: 0.3, y: 0.1, width: 0.2, height: 0.7), start: 0, end: 5)]).resolve(s, at: 1).scene
        XCTAssertEqual(r.presenceBox.cutoutHeightFraction, 0.7, accuracy: 1e-9)
        let w = 0.7 * 1080 * (1280.0 / 720) / 1920
        XCTAssertEqual(r.presenceBox.cutoutRightInset, 1 - (0.4 + w / 2), accuracy: 1e-9)
        XCTAssertEqual(r.presenceBox.bottomInset, s.presenceBox.bottomInset)   // untouched: the cutout is flush
    }

    func testPlacementIsKeyframedThroughTheResolve() {
        // Spec: editor-layers R10.4, R11.4
        let a = NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.356), b = NormRect(x: 0.5, y: 0.1, width: 0.4, height: 0.711)
        let o = overrides([.placement([RectKeyframe(t: 0, rect: a), RectKeyframe(t: 2, rect: b)], start: 0, end: 2, ease: .linear)])
        XCTAssertEqual(o.resolve(scene(), at: 1).scene.presenceBox.widthFraction, 0.3, accuracy: 1e-9)
    }

    // MARK: Shape (R12)

    func testShapeChangesTheLookAndTheAlphaUse() {
        // Spec: editor-layers R12.1
        let s = scene(shape: .circle, background: .blur, alpha: "backgroundEffect")
        let r = overrides([.shape(.square, start: 0, end: 5)]).resolve(s, at: 1).scene
        XCTAssertEqual(r.shape, "square")
        XCTAssertEqual(r.cameraShape, "square")
        XCTAssertEqual(r.alpha, "backgroundEffect", "a square still has Blur behind the person")
    }

    func testCutoutNeedsTheMaskAndFallsBackToTheRecordedShape() {
        // Spec: editor-layers R12.2
        let withMask = scene(shape: .circle, background: .blur, alpha: "backgroundEffect")
        let r = overrides([.shape(.cutout, start: 0, end: 5)]).resolve(withMask, at: 1).scene
        XCTAssertEqual(r.shape, "cutout")
        XCTAssertEqual(r.alpha, "cutout", "the layer's alpha is the person's mask")

        let noMask = scene(shape: .circle, alpha: "none")
        let kept = overrides([.shape(.cutout, start: 0, end: 5)]).resolve(noMask, at: 1).scene
        XCTAssertEqual(kept, noMask, "no mask in the take: the recorded shape stays")
        XCTAssertEqual(overrides([.shape(.presenterLarge, start: 0, end: 5)]).resolve(noMask, at: 1).scene.shape, "circle")
    }

    func testCutoutWithAGreenScreenNeedsNoMask() {
        // Spec: editor-layers R12.2
        let s = scene(shape: .circle, alpha: "none", removal: .greenScreen)
        let r = overrides([.shape(.cutout, start: 0, end: 5)]).resolve(s, at: 1).scene
        XCTAssertEqual(r.shape, "cutout")
        XCTAssertEqual(r.alpha, "none", "the renderer keys the raw picture")
    }

    func testLeavingCutoutForABubbleDropsTheCutoutAlpha() {
        // Spec: editor-layers R12.1
        let s = scene(shape: .cutout, alpha: "cutout")
        let r = overrides([.shape(.circle, start: 0, end: 5)]).resolve(s, at: 1).scene
        XCTAssertEqual(r.shape, "circle")
        XCTAssertEqual(r.alpha, "none")
    }

    func testCutoutAvailabilityFollowsTheAlphaRanges() {
        // Spec: editor-layers R12.3: a mask from 0 to 6 s and from 10 s; none from 6 to 10 s.
        var t = LayerTimeline()
        t.observe(scene(shape: .circle, background: .blur, alpha: "backgroundEffect"), at: 0)
        t.observe(scene(shape: .circle, alpha: "none"), at: 6)
        t.observe(scene(shape: .circle, background: .blur, alpha: "backgroundEffect"), at: 10)
        let index = LayerSceneIndex(events: t.events)
        let cutout = LayerEdit.shape(.cutout, start: 4, end: 12)
        XCTAssertEqual(LayerEditSupport.unavailableSpans(of: cutout, index: index, duration: 20),
                       [LayerEditSupport.Span(start: 6, end: 10)])
        XCTAssertEqual(LayerEditSupport.unavailableSpans(of: .shape(.cutout, start: 0, end: 5), index: index, duration: 20), [])
        XCTAssertEqual(LayerEditSupport.unavailableSpans(of: .shape(.cutout, start: 7, end: 30), index: index, duration: 20),
                       [LayerEditSupport.Span(start: 7, end: 10)])
        XCTAssertEqual(LayerEditSupport.unavailableSpans(of: .shape(.square, start: 0, end: 20), index: index, duration: 20), [],
                       "a bubble shape needs no mask")
        XCTAssertEqual(LayerEditSupport.unavailableSpans(of: .background(.blur, start: 5, end: 11), index: index, duration: 20),
                       [LayerEditSupport.Span(start: 6, end: 10)])
        XCTAssertEqual(LayerEditSupport.unavailableSpans(of: .background(.normal, start: 5, end: 11), index: index, duration: 20), [])
        XCTAssertEqual(LayerEditSupport.unavailableSpans(of: .hideCamera(start: 0, end: 20), index: index, duration: 20), [])
    }

    // MARK: Hide the camera (R13)

    func testHidingTheCameraFollowsTheSceneRules() {
        // Spec: editor-layers R13.1
        let bubble = overrides([.hideCamera(start: 0, end: 5)]).resolve(scene(), at: 1).scene
        XCTAssertFalse(bubble.showsCamera)
        XCTAssertTrue(bubble.showsContent)
        XCTAssertFalse(bubble.mirrorsCamera)
    }

    func testHidingThePresenterCameraGivesTheContentTheWholeScreen() {
        // Spec: editor-layers R13.2: with the camera on, Presenter shrinks the screen into a panel; off, it is the whole picture.
        let s = scene(shape: .presenterLarge, alpha: "cutout")
        let on = LayerEditSupport.contentRect(scene: s, screenSize: CGSize(width: 1920, height: 1080), canvas: canvas)!
        XCTAssertEqual(on.width, 1920 * 0.78, accuracy: 0.5)
        let hidden = overrides([.hideCamera(start: 0, end: 5)]).resolve(s, at: 1).scene
        let off = LayerEditSupport.contentRect(scene: hidden, screenSize: CGSize(width: 1920, height: 1080), canvas: canvas)!
        XCTAssertEqual(off, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertFalse(StageFrame.usesPresenterPanel(showsCamera: hidden.showsCamera, shape: .presenterLarge))
    }

    func testHidingBeatsAShapeAndAPlacementOnTheSameRange() {
        // Spec: editor-layers R13.1
        let o = overrides([.shape(.square, start: 0, end: 5), .hideCamera(start: 1, end: 2)])
        XCTAssertTrue(o.resolve(scene(), at: 0.5).scene.showsCamera)
        XCTAssertFalse(o.resolve(scene(), at: 1.5).scene.showsCamera)
        XCTAssertEqual(o.resolve(scene(), at: 1.5).scene.shape, "square")
    }

    // MARK: Camera background (R15)

    func testBackgroundBlurNeedsTheMaskAndNoneNeedsNothing() {
        // Spec: editor-layers R15.1, R15.2
        let withMask = scene(shape: .circle, background: .normal, alpha: "backgroundEffect")
        let blurred = overrides([.background(.blur, start: 0, end: 5)]).resolve(withMask, at: 1).scene
        XCTAssertEqual(blurred.background, "Blur")
        XCTAssertEqual(blurred.alpha, "backgroundEffect")
        let image = overrides([.background(.image, image: "forest", start: 0, end: 5)]).resolve(withMask, at: 1).scene
        XCTAssertEqual(image.background, "Image")
        XCTAssertEqual(image.backgroundImage, "forest")

        let none = overrides([.background(.normal, start: 0, end: 5)]).resolve(scene(background: .blur, alpha: "backgroundEffect"), at: 1).scene
        XCTAssertEqual(none.background, "Normal")
        XCTAssertEqual(none.alpha, "none")

        let noMask = scene(shape: .circle, alpha: "none")
        XCTAssertEqual(overrides([.background(.blur, start: 0, end: 5)]).resolve(noMask, at: 1).scene, noMask)
    }

    func testBackgroundOnACutoutChangesNothingThatShows() {
        // Spec: editor-layers R15.1: Cutout has its own removal and ignores the background.
        let s = scene(shape: .cutout, alpha: "cutout")
        XCTAssertEqual(overrides([.background(.blur, start: 0, end: 5)]).resolve(s, at: 1).scene.alpha, "cutout")
    }

    // MARK: Blur regions (R14)

    func testSeveralBlurRegionsAreActiveAtOnceInListOrder() {
        // Spec: editor-layers R14.2
        let a = NormRect(x: 0, y: 0, width: 0.2, height: 0.2), b = NormRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2)
        let o = overrides([.blur(a, start: 0, end: 5), .blur(b, strength: 1, style: .pixelate, start: 3, end: 8)])
        XCTAssertEqual(o.resolve(scene(), at: 1).blurs.map(\.region), [a])
        XCTAssertEqual(o.resolve(scene(), at: 4).blurs.map(\.region), [a, b])
        XCTAssertEqual(o.resolve(scene(), at: 4).blurs.last?.style, .pixelate)
        XCTAssertEqual(o.resolve(scene(), at: 6).blurs.map(\.region), [b])
        XCTAssertTrue(o.resolve(scene(), at: 9).blurs.isEmpty)
        XCTAssertEqual(o.resolve(scene(), at: 4).scene, scene(), "a blur is on the screen only: the camera scene is untouched")
    }

    func testBlurStrengthIsClamped() {
        // Spec: editor-layers R14.2
        let o = overrides([.blur(box, strength: 7, start: 0, end: 5)])
        XCTAssertEqual(o.resolve(scene(), at: 1).blurs.first?.strength, 1)
    }

    func testBlurRegionMapsToTheScreenLayersPixels() {
        // Spec: editor-layers R14.1: the whole display fills the canvas, so the region is the same fractions of the screen.
        let region = NormRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25)
        let content = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let r = LayerEditMath.screenRect(region: region, canvas: canvas, content: content, screenSize: CGSize(width: 3840, height: 2160))!
        XCTAssertEqual(r, CGRect(x: 960, y: 1080, width: 1920, height: 540))
    }

    func testBlurRegionThroughAWindowsMarginAndLetterbox() {
        // Spec: editor-layers R14.1: a 4:3 screen is drawn 1440 wide in the middle; a region over the bar misses it.
        let content = CGRect(x: 240, y: 0, width: 1440, height: 1080)
        let screen = CGSize(width: 1024, height: 768)
        let inside = LayerEditMath.screenRect(region: NormRect(x: 0.5, y: 0.5, width: 0.25, height: 0.25), canvas: canvas,
                                              content: content, screenSize: screen)!
        XCTAssertEqual(inside.minX, (960 - 240) * 1024 / 1440, accuracy: 1e-6)
        XCTAssertEqual(inside.minY, 540 * 768 / 1080, accuracy: 1e-6)
        XCTAssertEqual(inside.width, 480 * 1024 / 1440, accuracy: 1e-6)
        XCTAssertNil(LayerEditMath.screenRect(region: NormRect(x: 0, y: 0, width: 0.1, height: 0.5), canvas: canvas,
                                              content: content, screenSize: screen), "over the pillar bar: not on the screen")
        // Half over the bar: only the part on the screen.
        let edge = LayerEditMath.screenRect(region: NormRect(x: 0.1, y: 0, width: 0.1, height: 0.5), canvas: canvas,
                                            content: content, screenSize: screen)!
        XCTAssertEqual(edge.minX, 0, accuracy: 1e-6)
        XCTAssertEqual(edge.width, (384 - 240) * 1024 / 1440, accuracy: 1e-6)
    }

    func testBlurRegionOnThePlateAddsThePlateRect() {
        // Spec: editor-layers R14.1: the plate is the canvas with the screen drawn at `plateRect`.
        let plate = LayerRect(x: 100, y: 50, width: 1280, height: 720)
        let r = LayerEditMath.plateRect(region: NormRect(x: 0.5, y: 0.5, width: 0.25, height: 0.25), canvas: canvas,
                                        content: CGRect(x: 0, y: 0, width: 1920, height: 1080), plateRect: plate)!
        XCTAssertEqual(r, CGRect(x: 100 + 640, y: 50 + 360, width: 320, height: 180))
        XCTAssertEqual(LayerEditMath.coreImageRect(CGRect(x: 10, y: 20, width: 30, height: 40), height: 100),
                       CGRect(x: 10, y: 40, width: 30, height: 40))
    }

    func testPresenterContentIsWhereABlurIsMapped() {
        // Spec: editor-layers R14.1: the region is on the canvas, so with the Presenter panel the screen is smaller.
        let s = scene(shape: .presenterLarge, alpha: "cutout")
        let content = LayerEditSupport.contentRect(scene: s, screenSize: CGSize(width: 1920, height: 1080), canvas: canvas)!
        let r = LayerEditMath.screenRect(region: NormRect(x: 0, y: 0, width: 1, height: 1), canvas: canvas, content: content,
                                         screenSize: CGSize(width: 1920, height: 1080))!
        XCTAssertEqual(r.width, 1920, accuracy: 1e-6)
        XCTAssertEqual(r.height, 1080, accuracy: 1e-6)
        XCTAssertEqual(r.minX, 0, accuracy: 1e-6)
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

    func testZoomResolvesWithKeyframes() {
        // Spec: editor-layers R13.5
        let o = overrides([.zoom([RectKeyframe(t: 0, rect: NormRect(x: 0, y: 0, width: 1, height: 1)),
                                  RectKeyframe(t: 2, rect: NormRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))],
                                 start: 0, end: 4, ease: .linear)])
        XCTAssertEqual(o.resolve(scene(), at: 1).zoom?.width ?? 0, 0.75, accuracy: 1e-9)
        XCTAssertEqual(o.resolve(scene(), at: 3).zoom, NormRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertNil(o.resolve(scene(), at: 5).zoom)
    }

    // MARK: Through the cuts (R16)

    func testAnEditOnCutAwayTimeNeverShows() {
        // Spec: editor-layers R16.1: the take keeps 0 to 4 s and 6 to 10 s; an edit on 4 to 6 s is never asked for.
        let map = LayerTimeMap(pieces: [.init(editedStart: 0, length: 4, sourceStart: 0), .init(editedStart: 4, length: 4, sourceStart: 6)],
                               speed: [], videoStart: 0)
        let o = overrides([.hideCamera(start: 4, end: 6)])
        for final in stride(from: 0.0, to: 8.0, by: 0.05) {
            let recording = try! XCTUnwrap(map.recordingTime(atFinal: final))
            XCTAssertTrue(o.resolve(scene(), at: recording).scene.showsCamera, "final \(final) is recording \(recording)")
        }
        XCTAssertTrue(LayerEditSupport.isCutAway(.hideCamera(start: 4, end: 6), by: map))
        XCTAssertFalse(LayerEditSupport.isCutAway(.hideCamera(start: 3, end: 5), by: map))
        XCTAssertFalse(LayerEditSupport.isCutAway(.hideCamera(start: 5.9, end: 7), by: map))
    }

    func testAnEditFollowsItsFramesThroughSpeedAndCuts() {
        // Spec: editor-layers R16.2: recording 6.5 s is final 4.5 s after the cut, and a 2x stretch before it moves nothing
        // about which recording frames the edit covers.
        let map = LayerTimeMap(pieces: [.init(editedStart: 0, length: 4, sourceStart: 0), .init(editedStart: 4, length: 4, sourceStart: 6)],
                               speed: [EditSpeedRange(start: 1, end: 3, factor: 2)], videoStart: 0)
        let o = overrides([.hideCamera(start: 6, end: 7)])
        let shown = stride(from: 0.0, to: 7.0, by: 0.01).filter { final in
            !(o.resolve(scene(), at: map.recordingTime(atFinal: final) ?? 0).scene.showsCamera)
        }
        XCTAssertEqual(shown.first ?? 0, 3, accuracy: 0.011)    // edited 4 = final 3 (the 2x stretch saved 1 s)
        XCTAssertEqual(shown.last ?? 0, 3.99, accuracy: 0.011)
    }

    func testVideoStartMovesTheRecordingClockTheEditsLiveOn() {
        // Spec: editor-layers R16.2
        let map = LayerTimeMap(pieces: [.init(editedStart: 0, length: 10, sourceStart: 0)], speed: [], videoStart: 0.5)
        XCTAssertEqual(map.recordingTime(atFinal: 1), 0.5)
        XCTAssertTrue(LayerEditSupport.isCutAway(.hideCamera(start: 10, end: 11), by: map))
        XCTAssertFalse(LayerEditSupport.isCutAway(.hideCamera(start: 9.4, end: 11), by: map))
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
        XCTAssertEqual(LayerEditSet.sample.edits(of: .blurRegion).count, 2)
    }

    // MARK: The file (R17)

    func testPersistenceRoundTripKeepsEveryKind() throws {
        // Spec: editor-layers R17.1
        var set = LayerEditSet.sample
        var off = LayerEdit.background(.image, image: "forest", start: 1, end: 2)
        off.enabled = false
        set.add(off)
        let data = try XCTUnwrap(LayerEditStore.encode(set))
        let loaded = LayerEditStore.decode(data)
        XCTAssertEqual(loaded.set, set)
        XCTAssertNil(loaded.note)
        XCTAssertEqual(Set(set.edits.map(\.kind)), Set(LayerEditKind.allCases))
    }

    func testTheFileIsWrittenAndReadBesideTheLayersAndNothingElse() throws {
        // Spec: editor-layers R17.1
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("layer-edits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = Data("layers".utf8)
        try original.write(to: folder.appendingPathComponent("layers.json"))
        XCTAssertEqual(LayerEditStore.load(in: folder), LayerEditStore.Loaded(set: LayerEditSet(), note: nil), "no file: no edits, no note")
        let sample = LayerEditSet.sample
        XCTAssertTrue(LayerEditStore.save(sample, in: folder))
        XCTAssertEqual(LayerEditStore.load(in: folder).set, sample)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["layers-edit.json", "layers.json"])
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("layers.json")), original, "the original is never touched")
        XCTAssertTrue(LayerEditStore.save(LayerEditSet(), in: folder), "an empty list removes the file")
        XCTAssertFalse(FileManager.default.fileExists(atPath: LayerEditStore.url(in: folder).path))
    }

    func testAnotherVersionIsIgnoredWithOneLine() throws {
        // Spec: editor-layers R17.2
        let data = Data(#"{"version": 99, "edits": [{"anything": 1}]}"#.utf8)
        let loaded = LayerEditStore.decode(data)
        XCTAssertTrue(loaded.set.isEmpty)
        XCTAssertEqual(loaded.note, "The saved layer edits are from another version of Greenroom (99), so they are not used.")
    }

    func testACorruptFileIsIgnoredWithOneLine() {
        // Spec: editor-layers R17.3
        let loaded = LayerEditStore.decode(Data("not json".utf8))
        XCTAssertTrue(loaded.set.isEmpty)
        XCTAssertNotNil(loaded.note)
        XCTAssertNotNil(LayerEditStore.decode(Data(#"{"version": 1, "edits": 4}"#.utf8)).note)
    }

    func testAnEditOfAKindThisVersionDoesNotKnowIsLeftOutAndTheRestStay() throws {
        // Spec: editor-layers R17.3
        let good = LayerEdit.hideCamera(start: 1, end: 2)
        var json = try XCTUnwrap(String(data: try XCTUnwrap(LayerEditStore.encode(LayerEditSet(edits: [good]))), encoding: .utf8))
        json = json.replacingOccurrences(of: "\"edits\" : [", with:
            "\"edits\" : [{\"id\":\"\(UUID().uuidString)\",\"kind\":\"timeWarp\",\"start\":0,\"end\":1,\"enabled\":true},")
        let loaded = LayerEditStore.decode(Data(json.utf8))
        XCTAssertEqual(loaded.set.edits, [good])
    }

    func testMissingOptionalFieldsTakeTheirDefaults() throws {
        // Spec: editor-layers R17.2: a newer writer may leave a field out.
        let id = UUID()
        let data = Data(#"{"version":1,"edits":[{"id":"\#(id.uuidString)","kind":"blurRegion","start":1,"end":2,"region":{"x":0,"y":0,"width":0.5,"height":0.5}}]}"#.utf8)
        let e = try XCTUnwrap(LayerEditStore.decode(data).set.edits.first)
        XCTAssertTrue(e.enabled)
        XCTAssertEqual(e.style, .blur)
        XCTAssertEqual(e.strength, 0.6)
    }
}
