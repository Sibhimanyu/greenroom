import XCTest

final class FollowRulesTests: XCTestCase {
    private let src = (w: 1920.0, h: 1080.0)
    private func box(_ x: Double, _ y: Double, _ w: Double = 0.14, _ h: Double = 0.6) -> FollowBox { FollowBox(x: x, y: y, w: w, h: h) }
    private func det(_ b: FollowBox, _ a: [Double] = []) -> FollowDetection { FollowDetection(box: b, appearance: a) }
    private func hist(_ hot: Int) -> [Double] { var h = [Double](repeating: 0, count: 64); h[hot] = 1; return h }

    // MARK: crop

    func testCropKeepsBodyWithHeadroomAndAspect() {
        let body = box(0.4, 0.2)
        let aspect = 16.0 / 9
        let c = FollowRules.crop(for: body, source: src, aspect: aspect, outputWidth: 640)
        XCTAssertEqual(c.w * src.w / (c.h * src.h), aspect, accuracy: 0.001)
        XCTAssertLessThan(c.y, body.y, "headroom above the head")
        XCTAssertGreaterThanOrEqual(c.maxY, body.y + body.h * 0.55, "at least to the waist")
        XCTAssertLessThanOrEqual(c.maxY, 1.0001)
        XCTAssertGreaterThanOrEqual(c.x, 0)
        XCTAssertLessThanOrEqual(c.maxX, 1.0001)
    }

    func testCropShowsWholeBodyWhenItFits() {
        let body = box(0.4, 0.15, 0.12, 0.7)
        let c = FollowRules.crop(for: body, source: src, aspect: 1, outputWidth: 400)
        XCTAssertLessThanOrEqual(c.y, body.y)
        XCTAssertGreaterThanOrEqual(c.maxY, body.maxY)
    }

    func testCropIsClampedInsideTheFrameAtTheEdge() {
        let c = FollowRules.crop(for: box(0.0, 0.0, 0.1, 0.5), source: src, aspect: 16.0 / 9, outputWidth: 640)
        XCTAssertGreaterThanOrEqual(c.x, 0); XCTAssertGreaterThanOrEqual(c.y, 0)
        let d = FollowRules.crop(for: box(0.92, 0.5, 0.08, 0.5), source: src, aspect: 16.0 / 9, outputWidth: 640)
        XCTAssertLessThanOrEqual(d.maxX, 1.0001); XCTAssertLessThanOrEqual(d.maxY, 1.0001)
    }

    func testCropNeverZoomsPastTheLimit() {
        let c = FollowRules.crop(for: box(0.5, 0.5, 0.02, 0.05), source: src, aspect: 16.0 / 9, outputWidth: 1600)
        XCTAssertGreaterThanOrEqual(c.w * src.w, 1600 / 1.6 - 0.5)
    }

    func testAdaptedHoldsTheOldCropInANewShape() {
        let old = box(0.3, 0.2, 0.3, 0.5)
        let a = FollowRules.adapted(old, source: src, aspect: 1)
        XCTAssertEqual(a.w * src.w, a.h * src.h, accuracy: 0.01)
        XCTAssertLessThanOrEqual(a.x, old.x + 1e-9); XCTAssertGreaterThanOrEqual(a.maxX, old.maxX - 1e-9)
        XCTAssertGreaterThanOrEqual(a.y, 0); XCTAssertLessThanOrEqual(a.maxY, 1.0001)
    }

    // MARK: smoothing

    func testSmoothingHasNoJitterOnNoisyInput() {
        let k = src.h * (16.0 / 9) / src.w
        var s = FollowRules.Smoother(start: FollowRules.crop(for: box(0.4, 0.2), source: src, aspect: 16.0 / 9, outputWidth: 640))
        var xs: [Double] = []
        for i in 0..<200 {
            let n = sin(Double(i) * 12.9898) * 0.012
            let noisy = box(0.4 + n, 0.2 - n)
            let target = FollowRules.crop(for: noisy, source: src, aspect: 16.0 / 9, outputWidth: 640)
            xs.append(s.step(toward: target, dt: 0.1, shapeK: k).midX)
        }
        let travel = zip(xs, xs.dropFirst()).reduce(0) { $0 + abs($1.1 - $1.0) }
        XCTAssertLessThan(travel, 0.01, "inside the dead zone the crop does not pan")
    }

    func testDeadZoneThenFollowsALargeMove() {
        let k = src.h * (16.0 / 9) / src.w
        let start = FollowRules.crop(for: box(0.3, 0.2), source: src, aspect: 16.0 / 9, outputWidth: 640)
        var s = FollowRules.Smoother(start: start)
        let small = FollowRules.crop(for: box(0.31, 0.2), source: src, aspect: 16.0 / 9, outputWidth: 640)
        for _ in 0..<30 { _ = s.step(toward: small, dt: 0.1, shapeK: k) }
        XCTAssertEqual(s.current.midX, start.midX, accuracy: 1e-6)
        let far = FollowRules.crop(for: box(0.7, 0.2), source: src, aspect: 16.0 / 9, outputWidth: 640)
        var last = s.current.midX
        for _ in 0..<80 {
            let c = s.step(toward: far, dt: 0.1, shapeK: k)
            XCTAssertGreaterThanOrEqual(c.midX, last - 1e-9, "critically damped: no overshoot back")
            XCTAssertLessThanOrEqual(c.midX, far.midX + 1e-6)
            last = c.midX
        }
        XCTAssertEqual(last, far.midX, accuracy: 0.01)
    }

    // MARK: lost

    func testLostHoldsThenGivesUp() {
        let b = box(0.4, 0.2)
        let found: [(t: Double, box: FollowBox?)] = (0...50).map { i in (Double(i) * 0.1, i < 10 ? b : nil) }
        let frames = FollowRules.frames(found: found)
        XCTAssertEqual(frames[5].status, .tracking)
        XCTAssertEqual(frames[15].status, .holding)
        XCTAssertEqual(frames[15].box, b)
        XCTAssertEqual(frames[40].status, .lost)
        XCTAssertNil(frames[40].box)
        let spans = FollowRules.lostSpans(frames)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spans[0].start, 3.0, accuracy: 0.15)
    }

    func testPlanHoldsThenEasesOutToTheWholeCamera() {
        let b = box(0.4, 0.2)
        let found: [(t: Double, box: FollowBox?)] = (0...150).map { i in (Double(i) * 0.1, i <= 60 ? b : nil) }
        let keys = FollowRules.plan(frames: FollowRules.frames(found: found), start: 0, source: src, aspect: 16.0 / 9, outputWidth: 640)
        let at5 = FollowRules.crop(at: 5.0, in: keys)!
        let at7 = FollowRules.crop(at: 7.0, in: keys)!
        let at14 = FollowRules.crop(at: 14.5, in: keys)!
        XCTAssertLessThan(at5.w, 0.8, "cropped while tracking")
        XCTAssertEqual(at7.w, at5.w, accuracy: 0.02, "held, not snapped")
        XCTAssertEqual(at14.w, 1, accuracy: 0.03, "eased out to the whole camera")
        for (a, c) in zip(keys, keys.dropFirst()) { XCTAssertLessThan(abs(a.w - c.w), 0.2) }
    }

    func testPlanIsSmallAndReadable() {
        let b = box(0.4, 0.2)
        let found: [(t: Double, box: FollowBox?)] = (0...6000).map { (Double($0) * 0.1, b) }
        let keys = FollowRules.plan(frames: FollowRules.frames(found: found), start: 0, source: src, aspect: 16.0 / 9, outputWidth: 640)
        XCTAssertLessThan(keys.count, 200, "a still subject for ten minutes is a handful of keys")
        XCTAssertNil(FollowRules.crop(at: 1, in: []))
    }

    // MARK: identity

    func testIdentityJumpIsRejected() {
        let a = det(box(0.2, 0.2), hist(3))
        var tracker = FollowRules.Tracker(seed: a, at: 0)
        let other = det(box(0.75, 0.2), hist(40))
        XCTAssertNil(tracker.step(t: 0.5, detections: [other], tracked: nil, regions: [], screen: nil, cameraAspect: 16.0 / 9))
        let moved = det(box(0.23, 0.2), hist(3))
        XCTAssertNotNil(tracker.step(t: 1.0, detections: [other, moved], tracked: nil, regions: [], screen: nil, cameraAspect: 16.0 / 9))
        XCTAssertEqual(tracker.last.box.x, 0.23, accuracy: 1e-9)
    }

    func testSimilarPersonAtTheSameSpotWithAnotherColourIsRejected() {
        let a = det(box(0.2, 0.2), hist(3))
        XCTAssertNil(FollowRules.score(det(box(0.21, 0.2), hist(40)), against: a, lastT: 0, t: 0.1))
        XCTAssertNotNil(FollowRules.score(det(box(0.21, 0.2), hist(3)), against: a, lastT: 0, t: 0.1))
    }

    func testSizeChangeIsRejected() {
        let a = det(box(0.2, 0.2))
        XCTAssertNil(FollowRules.score(det(box(0.2, 0.2, 0.3, 1.0)), against: a, lastT: 0, t: 0.1))
    }

    // MARK: people on the slides

    func testStillPersonInsideAScreenLikeRegionIsRejected() {
        let slide = BrightRegion(box: FollowBox(x: 0.55, y: 0.05, w: 0.42, h: 0.5), meanLuma: 0.85)
        let screen = ScreenSample(aspect: 16.0 / 9, meanLuma: 0.8)
        let onSlide = box(0.7, 0.1, 0.1, 0.4)
        XCTAssertTrue(FollowRules.isScreenLike(slide, screen: screen, cameraAspect: 16.0 / 9))
        XCTAssertTrue(FollowRules.isOnSlide(onSlide, regions: [slide], screen: screen, cameraAspect: 16.0 / 9))
        XCTAssertFalse(FollowRules.isOnSlide(box(0.1, 0.2), regions: [slide], screen: screen, cameraAspect: 16.0 / 9))
        let dark = ScreenSample(aspect: 16.0 / 9, meanLuma: 0.2)
        XCTAssertFalse(FollowRules.isScreenLike(slide, screen: dark, cameraAspect: 16.0 / 9))

        // The speaker stands just left of the slide; a figure on the slide is similar in size and colour and within reach.
        var tracker = FollowRules.Tracker(seed: det(box(0.5, 0.1, 0.1, 0.4)), at: 0)
        let ghost = det(onSlide)
        var t = 0.5
        var seen = 0
        while t < 4 {
            if tracker.step(t: t, detections: [ghost], tracked: nil, regions: [slide], screen: screen, cameraAspect: 16.0 / 9) != nil { seen += 1 }
            t += 0.5
        }
        XCTAssertEqual(seen, 0)
    }

    func testStillWhileFollowedMovesIsRejectedWithoutAScreenRegion() {
        // The speaker walks; a "person" on the wall beside them does not move for four seconds.
        let wall = det(box(0.46, 0.15, 0.12, 0.45))
        var tracker = FollowRules.Tracker(seed: det(box(0.1, 0.15, 0.12, 0.45)), at: 0)
        var x = 0.1
        var t = 0.5
        while t <= 4.0 {
            x += 0.03
            XCTAssertNotNil(tracker.step(t: t, detections: [det(box(x, 0.15, 0.12, 0.45)), wall], tracked: nil, regions: [], screen: nil, cameraAspect: 16.0 / 9))
            t += 0.5
        }
        // Lost for a moment, only the still figure found, within reach of the last sighting: not taken.
        XCTAssertNil(tracker.step(t: 4.5, detections: [wall], tracked: nil, regions: [], screen: nil, cameraAspect: 16.0 / 9))
        // The same figure is taken by a tracker that has not seen it stand still (it could be anyone).
        var fresh = FollowRules.Tracker(seed: det(box(x, 0.15, 0.12, 0.45)), at: 4.0)
        XCTAssertNotNil(fresh.step(t: 4.5, detections: [wall], tracked: nil, regions: [], screen: nil, cameraAspect: 16.0 / 9))
    }

    func testOfferedLeavesOutSlidesAndStillOnes() {
        let slide = BrightRegion(box: FollowBox(x: 0.55, y: 0.05, w: 0.42, h: 0.5), meanLuma: 0.85)
        let people = [det(box(0.1, 0.3)), det(box(0.7, 0.1, 0.1, 0.4)), det(box(0.3, 0.3))]
        let offered = FollowRules.offered(people, movement: [0.2, 0.0, 0.0], regions: [slide],
                                          screen: ScreenSample(aspect: 16.0 / 9, meanLuma: 0.8), cameraAspect: 16.0 / 9)
        XCTAssertEqual(offered.map(\.box.x), [0.1])
        XCTAssertEqual(FollowRules.pick(at: 0.15, 0.5, in: people)?.box.x, 0.1)
        XCTAssertNil(FollowRules.pick(at: 0.9, 0.9, in: people))
    }

    func testBrightRegionFindsARectangleNotNoise() {
        let w = 40, h = 24
        var luma = [Double](repeating: 0.2, count: w * h)
        for y in 3..<15 { for x in 20..<38 { luma[y * w + x] = 0.9 } }
        luma[22 * w + 2] = 0.95
        let r = FollowRules.brightRegion(luma: luma, width: w, height: h)
        XCTAssertNotNil(r)
        XCTAssertEqual(r!.box.x, 0.5, accuracy: 0.01)
        XCTAssertNil(FollowRules.brightRegion(luma: [Double](repeating: 0.2, count: w * h), width: w, height: h))
    }

    func testHistogramSeparatesColours() {
        let w = 20, h = 20
        func fill(_ b: UInt8, _ g: UInt8, _ r: UInt8) -> [UInt8] { (0..<(w * h)).flatMap { _ in [b, g, r, 255] } }
        let area = FollowBox(x: 0.2, y: 0.1, w: 0.6, h: 0.8)
        let red = FollowRules.histogram(bgra: fill(0, 0, 220), width: w, height: h, box: area)
        let blue = FollowRules.histogram(bgra: fill(220, 0, 0), width: w, height: h, box: area)
        XCTAssertEqual(FollowRules.intersection(red, red), 1, accuracy: 1e-9)
        XCTAssertEqual(FollowRules.intersection(red, blue), 0, accuracy: 1e-9)
    }

    func testFollowTrackRoundTripsThroughAnEdit() throws {
        var track = FollowTrack(seedT: 1, seed: box(0.4, 0.2), sourceW: 1920, sourceH: 1080, aspect: 1.5, outputWidth: 400)
        track.keys = [FollowKey(t: 1, x: 0.1, y: 0.1, w: 0.5, h: 0.5), FollowKey(t: 2, x: 0.2, y: 0.1, w: 0.5, h: 0.5)]
        track.done = true
        let edit = LayerEdit.followPerson(track, start: 1, end: 20)
        let back = try JSONDecoder().decode(LayerEdit.self, from: JSONEncoder().encode(edit))
        XCTAssertEqual(back.kind, .followPerson)
        XCTAssertEqual(back.follow, track)
    }
}
