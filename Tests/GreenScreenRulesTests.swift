import XCTest

// Spec: studio-recording R67, green screen or person finding, chosen by itself.
final class GreenScreenRulesTests: XCTestCase {

    private func summary(_ fraction: Double, samples: Int = 500) -> GreenScreenRules.Summary {
        GreenScreenRules.Summary(greenFraction: fraction, samples: samples)
    }

    // MARK: Which pixels are screen green

    // Spec: studio-recording R67.1
    func testScreenGreensAreGreenAndRoomColoursAreNot() {
        XCTAssertTrue(GreenScreenRules.isScreenGreen(r: 20, g: 190, b: 40))     // a chroma-key green
        XCTAssertTrue(GreenScreenRules.isScreenGreen(r: 60, g: 140, b: 70))     // a darker, lit-unevenly green
        XCTAssertFalse(GreenScreenRules.isScreenGreen(r: 200, g: 160, b: 130))  // skin
        XCTAssertFalse(GreenScreenRules.isScreenGreen(r: 235, g: 235, b: 235))  // a white wall
        XCTAssertFalse(GreenScreenRules.isScreenGreen(r: 120, g: 130, b: 120))  // a grey-green wall: too pale
        XCTAssertFalse(GreenScreenRules.isScreenGreen(r: 5, g: 20, b: 8))       // nearly black
        XCTAssertFalse(GreenScreenRules.isScreenGreen(r: 40, g: 90, b: 200))    // blue
    }

    // MARK: What is measured (the background)

    private func bgra(_ w: Int, _ h: Int, fill: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
        var out = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let c = fill(x, y), i = (y * w + x) * 4
            out[i] = c.2; out[i + 1] = c.1; out[i + 2] = c.0
        } }
        return out
    }
    private let green: (UInt8, UInt8, UInt8) = (20, 190, 40), skin: (UInt8, UInt8, UInt8) = (200, 160, 130)

    // Spec: studio-recording R67.1
    func testWithoutAPersonMaskOnlyTheBorderBandIsMeasured() {
        // Green in the border band, skin in the middle: the middle is not looked at.
        let pixels = bgra(64, 36) { x, y in (x < 8 || x >= 56 || y < 4 || y >= 32) ? self.green : self.skin }
        let s = GreenScreenRules.summarize(bgra: pixels, width: 64, height: 36, personMask: nil)
        XCTAssertEqual(s.greenFraction, 1, accuracy: 0.001)
        XCTAssertGreaterThan(s.samples, 0)
        XCTAssertLessThan(s.samples, 64 * 36)
    }

    // Spec: studio-recording R67.1
    func testWithAPersonMaskThePersonIsLeftOut() {
        // A person in the middle wearing green: the clothes do not count, the (grey) room around does.
        let pixels = bgra(64, 36) { x, y in (x >= 24 && x < 40 && y >= 10) ? self.green : (200, 200, 200) }
        var mask = GreenScreenRules.Plane(width: 64, height: 36)
        for y in 10..<36 { for x in 24..<40 { mask[x, y] = 255 } }
        let s = GreenScreenRules.summarize(bgra: pixels, width: 64, height: 36, personMask: mask)
        XCTAssertEqual(s.greenFraction, 0, accuracy: 0.001, "green clothes must not make a screen")
    }

    // Spec: studio-recording R67.1
    func testAMaskThatFoundNobodyFallsBackToTheBorderBand() {
        let pixels = bgra(64, 36) { _, _ in self.green }
        let empty = GreenScreenRules.Plane(width: 64, height: 36)
        let s = GreenScreenRules.summarize(bgra: pixels, width: 64, height: 36, personMask: empty)
        XCTAssertEqual(s.greenFraction, 1, accuracy: 0.001)
        XCTAssertLessThan(s.samples, 64 * 36)   // the band, not the whole frame
    }

    // Spec: studio-recording R67.1
    func testTheMaskIsSampledAtItsOwnResolution() {
        let pixels = bgra(64, 36) { x, _ in x < 32 ? self.green : (200, 200, 200) }
        var mask = GreenScreenRules.Plane(width: 8, height: 4)       // coarse, like Vision's
        for y in 0..<4 { for x in 4..<8 { mask[x, y] = 255 } }       // the right half is the person
        let s = GreenScreenRules.summarize(bgra: pixels, width: 64, height: 36, personMask: mask)
        XCTAssertEqual(s.greenFraction, 1, accuracy: 0.001)          // the left half, all green
    }

    // MARK: Found and lost (hysteresis)

    // Spec: studio-recording R67.1
    func testFoundOnlyAfterTwoSecondsOfClearlyGreen() {
        var watch = GreenScreenWatch()
        XCTAssertNil(watch.ingest(summary(0.9), now: 0))
        XCTAssertNil(watch.ingest(summary(0.9), now: 1))
        XCTAssertFalse(watch.isFound)
        XCTAssertEqual(watch.ingest(summary(0.9), now: 2), .found)
        XCTAssertTrue(watch.isFound)
    }

    // Spec: studio-recording R67.1
    func testLostOnlyAfterTwoSecondsWithoutIt() {
        var watch = GreenScreenWatch.found
        XCTAssertNil(watch.ingest(summary(0.1), now: 0))
        XCTAssertNil(watch.ingest(summary(0.1), now: 1))
        XCTAssertTrue(watch.isFound)
        XCTAssertEqual(watch.ingest(summary(0.1), now: 2), .lost)
        XCTAssertFalse(watch.isFound)
    }

    // Spec: studio-recording R67.1
    func testFlickerNeverToggles() {
        var watch = GreenScreenWatch()
        for t in 0..<20 {
            let f = t % 2 == 0 ? 0.9 : 0.2          // lighting flicker: one good sample, one bad
            XCTAssertNil(watch.ingest(summary(f), now: Double(t)))
        }
        XCTAssertFalse(watch.isFound)
        var on = GreenScreenWatch.found
        for t in 0..<20 { XCTAssertNil(on.ingest(summary(t % 2 == 0 ? 0.1 : 0.8), now: Double(t))) }
        XCTAssertTrue(on.isFound)
    }

    // Spec: studio-recording R67.1
    func testBetweenTheThresholdsNothingChangesAndTheClockRestarts() {
        var watch = GreenScreenWatch()
        _ = watch.ingest(summary(0.9), now: 0)
        _ = watch.ingest(summary(0.5), now: 1)      // not clearly green: the two seconds start again
        XCTAssertNil(watch.ingest(summary(0.9), now: 2))
        XCTAssertNil(watch.ingest(summary(0.9), now: 3))
        XCTAssertEqual(watch.ingest(summary(0.9), now: 4), .found)
        var held = GreenScreenWatch.found
        for t in 0..<10 { XCTAssertNil(held.ingest(summary(0.5), now: Double(t))) }
        XCTAssertTrue(held.isFound)
    }

    // Spec: studio-recording R67.1
    func testTooFewSamplesSayNothing() {
        var watch = GreenScreenWatch()
        _ = watch.ingest(summary(0.9), now: 0)
        _ = watch.ingest(summary(0.9, samples: 3), now: 1)     // nothing to measure: starts again
        XCTAssertNil(watch.ingest(summary(0.9), now: 2))
        XCTAssertFalse(watch.isFound)
    }

    // Spec: studio-recording R67.1
    func testResetForgetsEverything() {
        var watch = GreenScreenWatch.found
        watch.reset()
        XCTAssertFalse(watch.isFound)
    }

    // MARK: Rates (R67.3, R67.5)

    // Spec: studio-recording R67.3
    func testPersonFindingRunsEveryFrameUntilKeyingThenAboutFiveASecond() {
        XCTAssertEqual(GreenScreenRules.personFindingInterval(keying: false), 0)
        XCTAssertEqual(GreenScreenRules.personFindingInterval(keying: true), 0.2, accuracy: 0.0001)
        var gate = IntervalGate()
        var runs = 0
        for frame in 0..<90 where gate.due(now: Double(frame) / 30, interval: 0.2) { runs += 1 }   // 3 s at 30 fps
        XCTAssertEqual(Double(runs), 15, accuracy: 1)
        var every = IntervalGate()
        XCTAssertTrue((0..<10).allSatisfy { every.due(now: Double($0) / 30, interval: 0) })
    }

    // Spec: studio-recording R67.1
    func testTheCheckRunsAboutOnceASecond() {
        var gate = IntervalGate()
        var runs = 0
        for frame in 0..<150 where gate.due(now: Double(frame) / 30, interval: GreenScreenRules.measureInterval) { runs += 1 }
        XCTAssertEqual(runs, 5)
    }

    // MARK: The mask (R67.2, R67.3)

    private func plane(_ w: Int, _ h: Int, _ f: (Int, Int) -> UInt8) -> GreenScreenRules.Plane {
        var p = GreenScreenRules.Plane(width: w, height: h)
        for y in 0..<h { for x in 0..<w { p[x, y] = f(x, y) } }
        return p
    }

    // Spec: studio-recording R67.2
    func testInsideTheScreenTheKeyDecides() {
        // Key: green everywhere (alpha 0) except a person in the middle (alpha 255); no guard.
        let key = plane(60, 40) { x, y in (x >= 20 && x < 40 && y >= 10) ? 255 : 0 }
        let out = GreenScreenRules.combine(key: key, personGuard: nil)
        XCTAssertEqual(out[30, 20], 255)
        XCTAssertEqual(out[5, 5], 0)
    }

    // Spec: studio-recording R67.3
    func testGreenClothesNeverCutThePersonOut() {
        // The key sees a hole where the shirt is green; the guard knows the person is there.
        let key = plane(60, 40) { x, y in (x >= 20 && x < 40 && y >= 10 && !(y >= 25 && x >= 25 && x < 35)) ? 255 : 0 }
        let guardMask = plane(60, 40) { x, y in (x >= 20 && x < 40 && y >= 10) ? 255 : 0 }
        let out = GreenScreenRules.combine(key: key, personGuard: guardMask)
        XCTAssertEqual(out[30, 30], 255, "the green shirt is in the guard")
        XCTAssertEqual(out[5, 5], 0)
    }

    // Spec: studio-recording R67.3
    func testWhereTheScreenDoesNotReachTheGuardDecides() {
        // The screen covers only x >= 30. Left of it is the room: the key says "keep" (not green) but that is not a person.
        let key = plane(60, 40) { x, y in x < 30 ? 255 : ((x >= 40 && x < 50 && y >= 10) ? 255 : 0) }
        let guardMask = plane(60, 40) { x, y in (x >= 40 && x < 50 && y >= 10) ? 255 : 0 }
        let out = GreenScreenRules.combine(key: key, personGuard: guardMask)
        XCTAssertEqual(out[10, 20], 0, "the room beyond the screen is not the person")
        XCTAssertEqual(out[45, 20], 255, "the person in front of the screen")
        // The person standing outside the screen is found by the guard alone.
        let guard2 = plane(60, 40) { x, y in (x >= 5 && x < 15 && y >= 10) ? 255 : 0 }
        XCTAssertEqual(GreenScreenRules.combine(key: key, personGuard: guard2)[10, 20], 255)
    }

    // Spec: studio-recording R67.6
    func testWithoutAGuardTheKeyAloneStillCutsInsideTheScreen() {
        let key = plane(60, 40) { x, y in (x >= 20 && x < 40 && y >= 10) ? 255 : 0 }
        XCTAssertEqual(GreenScreenRules.combine(key: key, personGuard: nil)[30, 30], 255)
    }

    // Spec: studio-recording R67.3
    func testAGuardOfADifferentSizeIsSampledNotStretchedWrong() {
        let key = plane(60, 40) { _, _ in 0 }
        let guardMask = plane(6, 4) { x, _ in x >= 3 ? 255 : 0 }     // right half
        let out = GreenScreenRules.combine(key: key, personGuard: guardMask)
        XCTAssertEqual(out[50, 20], 255)
        XCTAssertEqual(out[10, 20], 0)
    }

    // Spec: studio-recording R67.3
    func testAGuardsLooseEdgeNeverBringsTheGreenBackInsideTheScreen() {
        let key = plane(60, 40) { x, y in (x >= 20 && x < 40 && y >= 10) ? 255 : 0 }
        let loose = plane(60, 40) { x, y in (x >= 18 && x < 42 && y >= 8) ? 255 : 0 }    // Vision's mask, 2 px wide all round
        let out = GreenScreenRules.combine(key: key, personGuard: loose)
        XCTAssertEqual(out[19, 25], 0, "the guard's slop is green screen")
        XCTAssertEqual(out[41, 25], 0)
        XCTAssertEqual(out[30, 25], 255)
    }

    // Spec: studio-recording R67.7
    func testAHandThatMovedAwayLeavesNoGreenBehind() {
        // The guard was found while the hand was at x 20..<60; the clothes come from that frame. Now the hand is at x 90..<130.
        let was = plane(200, 120) { x, y in (x >= 20 && x < 60 && y >= 30) ? 255 : 0 }
        let clothes = GreenScreenRules.greenClothes(key: was, personGuard: was)
        let now = plane(200, 120) { x, y in (x >= 90 && x < 130 && y >= 30) ? 255 : 0 }
        let out = GreenScreenRules.combine(key: now, personGuard: was, clothes: clothes)
        XCTAssertEqual(out[40, 80], 0, "the screen shows again where the hand was")
        XCTAssertEqual(out[110, 80], 255, "the hand where it is now")
    }

    // Spec: studio-recording R67.7
    func testTheGapsBetweenFingersAreScreenAndAShirtIsClothes() {
        // Vision's mask is one blob over fingers 6 px apart; the key sees the screen between them.
        let blob = plane(300, 200) { x, y in (x >= 20 && x < 80 && y >= 20 && y < 80) || (x >= 120 && x < 220 && y >= 60) ? 255 : 0 }
        let key = plane(300, 200) { x, y in
            if x >= 120 && x < 220 && y >= 60 { return 0 }                       // a green shirt
            return (x >= 20 && x < 80 && y >= 20 && y < 80 && x % 12 < 6) ? 255 : 0
        }
        let clothes = GreenScreenRules.greenClothes(key: key, personGuard: blob)
        XCTAssertEqual(clothes[45, 50], 0, "between two fingers")
        XCTAssertEqual(clothes[170, 130], 255, "the shirt")
    }

    // Spec: studio-recording R67.9
    private func picture(_ f: (Int, Int) -> Bool) -> [UInt8] {   // true: screen green, false: a beige room or a person
        (0..<(64 * 36)).flatMap { i -> [UInt8] in f(i % 64, i / 64) ? [40, 180, 30, 255] : [150, 180, 200, 255] }
    }
    private let sitter = { (x: Int, y: Int) in x >= 22 && x < 42 && y >= 10 }

    func testAScreenThatFillsThePictureIsKnownAndAStripOfRoomIsNot() {
        let mask = plane(64, 36) { self.sitter($0, $1) ? 255 : 0 }
        XCTAssertTrue(GreenScreenRules.fillsAround(bgra: picture { !self.sitter($0, $1) }, width: 64, height: 36, personMask: mask))
        XCTAssertFalse(GreenScreenRules.fillsAround(bgra: picture { x, y in x < 60 && !self.sitter(x, y) }, width: 64, height: 36, personMask: mask))
        XCTAssertFalse(GreenScreenRules.fillsAround(bgra: picture { _, _ in true }, width: 64, height: 36, personMask: plane(64, 36) { _, _ in 0 }), "nobody found says nothing")
    }

    func testTheEdgesTellWhenTheRoomShowsAgain() {
        XCTAssertTrue(GreenScreenRules.fillsEdges(bgra: picture { !self.sitter($0, $1) }, width: 64, height: 36))
        XCTAssertTrue(GreenScreenRules.fillsEdges(bgra: picture { x, y in y < 28 }, width: 64, height: 36), "arms along the bottom are not the room")
        XCTAssertFalse(GreenScreenRules.fillsEdges(bgra: picture { x, y in x < 60 && !self.sitter(x, y) }, width: 64, height: 36))
    }

    func testOneLookNeverChangesTheCoverage() {
        var c = ScreenCoverage()
        XCTAssertFalse(c.ingest(true)); XCTAssertFalse(c.fills)
        XCTAssertTrue(c.ingest(true)); XCTAssertTrue(c.fills)
        XCTAssertFalse(c.ingest(false)); XCTAssertFalse(c.ingest(true)); XCTAssertFalse(c.ingest(false)); XCTAssertTrue(c.fills)
        XCTAssertTrue(c.ingest(false)); XCTAssertFalse(c.fills)
    }

    // Spec: studio-recording R67.8
    func testAPauseKeepsTheScreenFound() {
        var watch = GreenScreenWatch.found
        watch.pause()
        XCTAssertTrue(watch.isFound)
    }

    // Spec: studio-recording R67.3
    func testAPersonCutByTheFramesEdgeStaysWholeThere() {
        let eroded = GreenScreenRules.eroded(plane(20, 20) { x, _ in x >= 10 ? 255 : 0 }, radius: 2)
        XCTAssertEqual(eroded[19, 10], 255, "the right edge of the frame is not an edge of the person")
        XCTAssertEqual(eroded[11, 10], 0)
        XCTAssertEqual(eroded[13, 10], 255)
    }

    // Spec: studio-recording R67.4
    func testTheNoteIsSilentWithoutAScreenAndPlainForOneCamera() {
        XCTAssertEqual(GreenScreenRules.noteLines(found: []), [])
        XCTAssertEqual(GreenScreenRules.noteLines(found: [false]), [])
        XCTAssertEqual(GreenScreenRules.noteLines(found: [true]), ["Green screen in use"])
    }

    // Spec: studio-recording R67.4
    func testWithTwoCamerasTheNoteNamesTheOnesThatHaveAScreen() {
        XCTAssertEqual(GreenScreenRules.noteLines(found: [true, false]), ["Camera 1: green screen in use"])
        XCTAssertEqual(GreenScreenRules.noteLines(found: [false, true]), ["Camera 2: green screen in use"])
        XCTAssertEqual(GreenScreenRules.noteLines(found: [true, true]),
                       ["Camera 1: green screen in use", "Camera 2: green screen in use"])
    }
}
