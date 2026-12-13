import XCTest

// Spec: studio-recording R40, Follow the speaker (the pure framing rules).
final class FollowFramingRulesTests: XCTestCase {
    private let hd = CGSize(width: 1920, height: 1080)
    private let accuracy = 1e-6

    /// A standing person: `height` of the frame tall, feet at `feet` (top-left origin), centred on `x`.
    private func person(x: Double, height: Double = 0.5, feet: Double = 0.8, conf: Float = 0.9) -> FollowFraming.Detection {
        FollowFraming.Detection(rect: CGRect(x: x - height * 0.15, y: feet - height, width: height * 0.3, height: height), confidence: conf)
    }

    /// Runs `seconds` at 30 fps, a detection pass every third frame; `seen` gives the people at a time.
    @discardableResult
    private func run(_ f: inout FollowFraming, from start: Double, seconds: Double,
                     seen: (Double) -> [FollowFraming.Detection]) -> [CGRect] {
        var crops: [CGRect] = []
        var t = start
        var n = 0
        while t < start + seconds {
            if n % 3 == 0 { f.ingest(seen(t), at: t) }
            crops.append(f.advance(to: t))
            t += 1.0 / 30; n += 1
        }
        return crops
    }

    private func assertInside(_ r: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(r.minX, -accuracy, file: file, line: line)
        XCTAssertGreaterThanOrEqual(r.minY, -accuracy, file: file, line: line)
        XCTAssertLessThanOrEqual(r.maxX, 1 + accuracy, file: file, line: line)
        XCTAssertLessThanOrEqual(r.maxY, 1 + accuracy, file: file, line: line)
    }

    private func assertAspect(_ r: CGRect, _ size: CGSize, _ aspect: Double = 16.0 / 9, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Double(r.width * size.width / (r.height * size.height)), aspect, accuracy: 1e-6, file: file, line: line)
    }

    // MARK: Conventions

    // Spec: studio-recording R40.3
    func testVisionBottomLeftBecomesTopLeft() {
        let d = FollowFraming.Detection.fromVision(CGRect(x: 0.2, y: 0.1, width: 0.1, height: 0.4), confidence: 1)
        XCTAssertEqual(d.rect.minY, 0.5, accuracy: accuracy)
        XCTAssertEqual(d.rect.height, 0.4, accuracy: accuracy)
    }

    // Spec: studio-recording R40.2
    func testAFaceStandsInForABody() {
        let face = FollowFraming.Detection(rect: CGRect(x: 0.45, y: 0.3, width: 0.04, height: 0.07), confidence: 0.9)
        let body = face.bodyFromFace().rect
        XCTAssertEqual(body.midX, face.rect.midX, accuracy: accuracy)
        XCTAssertLessThan(body.minY, face.rect.minY)
        XCTAssertGreaterThan(body.height, face.rect.height * 4)
    }

    // MARK: Start and a single person

    // Spec: studio-recording R40.3
    func testStartsOnTheWholeFrameAndStaysThereWithNobody() {
        var f = FollowFraming(sourceSize: hd)
        let crops = run(&f, from: 0, seconds: 5) { _ in [] }
        for c in crops { XCTAssertEqual(c, CGRect(x: 0, y: 0, width: 1, height: 1)) }
    }

    // Spec: studio-recording R40.3
    func testACentredPersonIsFramedWithHeadroomAndFill() {
        var f = FollowFraming(sourceSize: hd)
        let crops = run(&f, from: 0, seconds: 8) { _ in [self.person(x: 0.5, height: 0.5)] }
        let c = crops.last!
        XCTAssertEqual(c.midX, 0.5, accuracy: 0.01)
        // 0.5 tall in the frame, fill 0.7: the crop is 0.714 tall.
        XCTAssertEqual(Double(c.height), 0.5 / 0.7, accuracy: 0.02)
        // Headroom is about 10% of the crop height above the head (head at y 0.3).
        XCTAssertEqual(Double(0.3 - c.minY) / Double(c.height), 0.10, accuracy: 0.02)
        assertAspect(c, hd); assertInside(c)
    }

    // Spec: studio-recording R40.3
    func testAPersonAtTheEdgeShiftsTheCropInsteadOfShrinkingIt() {
        for x in [0.04, 0.96] {
            var f = FollowFraming(sourceSize: hd)
            let crops = run(&f, from: 0, seconds: 8) { _ in [self.person(x: x, height: 0.5)] }
            let c = crops.last!
            assertInside(c); assertAspect(c, hd)
            XCTAssertEqual(Double(c.height), 0.5 / 0.7, accuracy: 0.02, "size kept, only shifted")
            XCTAssertEqual(x < 0.5 ? Double(c.minX) : Double(1 - c.maxX), 0, accuracy: 0.005)
        }
    }

    // Spec: studio-recording R40.3
    func testAPersonLeftOrRightOfCentreIsFollowedThere() {
        var f = FollowFraming(sourceSize: hd)
        let crops = run(&f, from: 0, seconds: 8) { _ in [self.person(x: 0.42, height: 0.5)] }
        XCTAssertEqual(crops.last!.midX, 0.42, accuracy: 0.02)
    }

    // Spec: studio-recording R40.3
    func testATinyPersonOrALowConfidenceOneIsIgnored() {
        var f = FollowFraming(sourceSize: hd)
        let crops = run(&f, from: 0, seconds: 5) { _ in [self.person(x: 0.42, height: 0.02), self.person(x: 0.6, height: 0.5, conf: 0.1)] }
        XCTAssertEqual(crops.last!, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    // MARK: Steadiness

    // Spec: studio-recording R40.3
    func testSmallMovesInsideTheDeadZoneKeepTheCropStill() {
        var f = FollowFraming(sourceSize: hd)
        run(&f, from: 0, seconds: 8) { _ in [self.person(x: 0.5, height: 0.5)] }
        let before = f.crop
        // Wobble by 2% of the frame width (the crop is about 0.71 wide, so well inside 8% of it).
        let crops = run(&f, from: 8, seconds: 6) { t in [self.person(x: 0.5 + (Int(t * 10) % 2 == 0 ? 0.02 : -0.02), height: 0.5)] }
        for c in crops {
            XCTAssertEqual(c.midX, before.midX, accuracy: 0.004)
            XCTAssertEqual(Double(c.width), Double(before.width), accuracy: 0.004)
        }
    }

    // Spec: studio-recording R40.3
    func testWalkingAcrossFollowsSmoothlyWithoutOvershoot() {
        var f = FollowFraming(sourceSize: hd)
        run(&f, from: 0, seconds: 6) { _ in [self.person(x: 0.4, height: 0.5)] }
        let crops = run(&f, from: 6, seconds: 8) { t in [self.person(x: min(0.65, 0.4 + (t - 6) * 0.1), height: 0.5)] }
        let centres = crops.map { Double($0.midX) }
        XCTAssertEqual(centres.last!, 0.65, accuracy: 0.03)
        // Never beyond the person, never backwards by more than a hair, no frame-to-frame jump.
        XCTAssertLessThanOrEqual(centres.max()!, 0.65 + 0.01)
        for (a, b) in zip(centres, centres.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b - a, -0.002)
            XCTAssertLessThan(abs(b - a), 0.02)
        }
        for c in crops { assertInside(c); assertAspect(c, hd) }
    }

    // Spec: studio-recording R40.3
    func testAJumpAcrossTheStageTakesAboutASecondAndDoesNotOvershoot() {
        var f = FollowFraming(sourceSize: hd)
        run(&f, from: 0, seconds: 6) { _ in [self.person(x: 0.35, height: 0.5)] }
        let start = f.crop.midX
        let crops = run(&f, from: 6, seconds: 5) { _ in [self.person(x: 0.65, height: 0.5)] }
        XCTAssertLessThanOrEqual(crops.map { Double($0.midX) }.max()!, 0.65 + 0.005)
        let half = crops.firstIndex { Double($0.midX) >= Double(start) + 0.15 }!
        let nearly = crops.firstIndex { Double($0.midX) >= 0.65 - 0.03 }!
        XCTAssertLessThan(Double(nearly) / 30, 2.5)
        XCTAssertGreaterThan(Double(half) / 30, 0.2, "it eases, it does not snap")
    }

    // Spec: studio-recording R40.3
    func testTheSpringIsStableOnALongPauseAndNeverPassesTheTarget() {
        var v = 0.0
        XCTAssertEqual(FollowFraming.smoothDamp(0, 1, &v, 0.7, 10, 30), 1, accuracy: 0.001)
        var v2 = 0.5
        XCTAssertLessThanOrEqual(FollowFraming.smoothDamp(0.9, 1, &v2, 0.7, 1, 0.5), 1)
    }

    // MARK: Several people

    // Spec: studio-recording R40.3
    func testTwoPeopleWhoFitAreFramedTogether() {
        var f = FollowFraming(sourceSize: hd)
        let crops = run(&f, from: 0, seconds: 10) { _ in [self.person(x: 0.35, height: 0.5), self.person(x: 0.6, height: 0.45)] }
        let c = crops.last!
        XCTAssertLessThanOrEqual(Double(c.minX), 0.35 - 0.04)
        XCTAssertGreaterThanOrEqual(Double(c.maxX), 0.6 + 0.04)
    }

    // Spec: studio-recording R40.3
    func testTwoPeopleWhoDoNotFitFrameTheBiggerOne() {
        var f = FollowFraming(sourceSize: hd)
        let crops = run(&f, from: 0, seconds: 10) { _ in [self.person(x: 0.08, height: 0.6), self.person(x: 0.93, height: 0.4)] }
        let c = crops.last!
        XCTAssertLessThan(Double(c.midX), 0.5, "near the bigger person on the left")
        XCTAssertLessThan(Double(c.maxX), 0.93 - 0.03, "the far, smaller person is left out")
    }

    // Spec: studio-recording R40.3
    func testTheSubjectIsStickyUntilAnotherIsClearlyBiggerForAWhile() {
        var f = FollowFraming(sourceSize: hd)
        let left = { self.person(x: 0.08, height: 0.5) }
        // A second person, slightly bigger (not clearly), far away: no flip even after a long time.
        run(&f, from: 0, seconds: 3) { _ in [left()] }
        run(&f, from: 3, seconds: 10) { _ in [left(), self.person(x: 0.93, height: 0.55)] }
        XCTAssertLessThan(Double(f.crop.midX), 0.5)
        // Clearly bigger, but only briefly: still the left person.
        run(&f, from: 13, seconds: 1.0) { _ in [left(), self.person(x: 0.93, height: 0.6)] }
        XCTAssertLessThan(Double(f.crop.midX), 0.5)
        run(&f, from: 14, seconds: 3) { _ in [left(), self.person(x: 0.93, height: 0.55)] }
        XCTAssertLessThan(Double(f.crop.midX), 0.5)
        // Clearly bigger for longer than 1.5 s: it takes over.
        run(&f, from: 17, seconds: 8) { _ in [left(), self.person(x: 0.93, height: 0.6)] }
        XCTAssertGreaterThan(Double(f.crop.midX), 0.5)
    }

    // MARK: Lost and found

    // Spec: studio-recording R40.3
    func testLostHoldsThenWidensThenEasesBackIn() {
        var f = FollowFraming(sourceSize: hd)
        run(&f, from: 0, seconds: 8) { _ in [self.person(x: 0.42, height: 0.5)] }
        let framed = f.crop
        // Gone: held for 2 s.
        let held = run(&f, from: 8, seconds: 1.9) { _ in [] }
        for c in held { XCTAssertEqual(c, framed) }
        // Then eases out to the whole frame, no snap.
        let out = run(&f, from: 9.9, seconds: 6) { _ in [] }
        XCTAssertEqual(out.last!.width, 1, accuracy: 0.001)
        let steps = zip(out, out.dropFirst()).map { abs(Double($1.width - $0.width)) }
        XCTAssertLessThan(steps.max()!, 0.03)
        // Found again: eases back in.
        let back = run(&f, from: 16, seconds: 6) { _ in [self.person(x: 0.42, height: 0.5)] }
        XCTAssertLessThan(abs(Double(back[0].width) - 1), 0.05, "no snap on the first frame")
        XCTAssertEqual(Double(back.last!.height), 0.5 / 0.7, accuracy: 0.03)
        XCTAssertEqual(back.last!.midX, 0.42, accuracy: 0.03)
    }

    // MARK: Limits

    // Spec: studio-recording R40.3
    func testZoomIsLimitedByPixelHeightAndMaxZoom() {
        // 1080p: a crop below 720 px tall is not allowed, so a small person zooms only to 2/3.
        var hdf = FollowFraming(sourceSize: hd)
        XCTAssertEqual(hdf.tightest, 720.0 / 1080, accuracy: accuracy)
        let c1 = run(&hdf, from: 0, seconds: 10) { _ in [self.person(x: 0.5, height: 0.2)] }.last!
        XCTAssertEqual(Double(c1.height) * 1080, 720, accuracy: 25)
        // 4K: the 720 px floor is far off, max zoom 2.5 holds.
        var uhd = FollowFraming(sourceSize: CGSize(width: 3840, height: 2160))
        XCTAssertEqual(uhd.tightest, 0.4, accuracy: accuracy)
        let c2 = run(&uhd, from: 0, seconds: 10) { _ in [self.person(x: 0.5, height: 0.1)] }.last!
        XCTAssertEqual(Double(c2.width), 0.4, accuracy: 0.015)
        // A small source cannot zoom at all.
        let small = FollowFraming(sourceSize: CGSize(width: 640, height: 360))
        XCTAssertEqual(small.tightest, 1, accuracy: accuracy)
    }

    // Spec: studio-recording R40.3
    func testTheAspectIsExactAndTheCropInsideForOddSourcesAndOutputs() {
        let sources = [CGSize(width: 1920, height: 1080), CGSize(width: 1440, height: 1080), CGSize(width: 1080, height: 1920),
                       CGSize(width: 3840, height: 1600)]
        for size in sources {
            for aspect in [16.0 / 9, 1.0, 9.0 / 16] {
                var config = FollowFraming.Config(); config.outputAspect = aspect
                var f = FollowFraming(sourceSize: size, config: config)
                let crops = run(&f, from: 0, seconds: 8) { t in [self.person(x: 0.2 + 0.03 * t, height: 0.5)] }
                for c in crops { assertInside(c); assertAspect(c, size, aspect) }
            }
        }
    }

    // Spec: studio-recording R40.3
    func testAFullHeightPersonIsCentredNotPinned() {
        var f = FollowFraming(sourceSize: hd)
        let c = run(&f, from: 0, seconds: 8) { _ in [self.person(x: 0.5, height: 0.95, feet: 0.98)] }.last!
        assertInside(c)
        XCTAssertEqual(c.midX, 0.5, accuracy: 0.02)
    }
}
