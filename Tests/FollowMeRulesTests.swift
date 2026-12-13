import XCTest

// Spec: studio-recording R59, Follow me on stage (the pure rules: framing walk, saved choice, paths, crop placement, cost).
final class FollowMeRulesTests: XCTestCase {
    private let hd = CGSize(width: 1920, height: 1080)

    private func person(x: Double, height: Double = 0.5, feet: Double = 0.85) -> FollowFraming.Detection {
        FollowFraming.Detection(rect: CGRect(x: x - height * 0.15, y: feet - height, width: height * 0.3, height: height), confidence: 0.9)
    }

    /// A presenter's evening at 30 fps with a detection pass every third frame: stands, walks left to right, pauses,
    /// leaves, comes back. Returns the crops with the time of each.
    private func walk(_ f: inout FollowFraming) -> [(t: Double, crop: CGRect, seen: Bool)] {
        var out: [(Double, CGRect, Bool)] = []
        var t = 0.0, n = 0
        func seen(_ t: Double) -> Double? {
            switch t {
            case ..<4: return 0.25                           // stands on the left
            case ..<12: return 0.25 + (t - 4) * 0.05         // walks right at 5% of the frame a second
            case ..<18: return 0.65                          // pauses
            case ..<26: return nil                           // leaves
            default: return 0.5                              // comes back
            }
        }
        while t < 34 {
            let x = seen(t)
            if n % 3 == 0 { f.ingest(x.map { [person(x: $0)] } ?? [], at: t) }
            out.append((t, f.advance(to: t), x != nil))
            t += 1.0 / 30; n += 1
        }
        return out
    }

    // Spec: studio-recording R59.1
    func testTheWalkIsSmoothFollowedHeldAndReleased() {
        var f = FollowFraming(sourceSize: hd)
        let steps = walk(&f)
        // Smooth: no frame moves the centre by more than the speed limit (1 frame width a second = 0.034 a frame) and the
        // size changes slowly.
        for (a, b) in zip(steps, steps.dropFirst()) {
            XCTAssertLessThan(abs(Double(b.crop.midX - a.crop.midX)), 1.0 / 30 + 1e-9, "pan per frame at \(b.t)")
            XCTAssertLessThan(abs(Double(b.crop.width - a.crop.width)), 0.8 / 30 + 1e-9, "zoom per frame at \(b.t)")
            XCTAssertGreaterThanOrEqual(b.crop.minX, -1e-9); XCTAssertLessThanOrEqual(b.crop.maxX, 1 + 1e-9)
            XCTAssertGreaterThanOrEqual(b.crop.minY, -1e-9); XCTAssertLessThanOrEqual(b.crop.maxY, 1 + 1e-9)
            XCTAssertEqual(Double(b.crop.width * hd.width / (b.crop.height * hd.height)), 16.0 / 9, accuracy: 1e-6)
        }
        // Dead zone: while they stand still at the start (after the first framing settled) the crop does not drift.
        let still = steps.filter { $0.t > 3 && $0.t < 4 }.map { Double($0.crop.midX) }
        XCTAssertLessThan(still.max()! - still.min()!, 0.004)
        // Followed: at the pause (t 17) the crop is on them, never past them.
        let atPause = steps.first { $0.t >= 17.9 }!
        XCTAssertEqual(Double(atPause.crop.midX), 0.65, accuracy: 0.03)
        XCTAssertLessThanOrEqual(steps.filter { $0.t < 18 }.map { Double($0.crop.midX) }.max()!, 0.65 + 0.01)
        // Hold: they left at 18; for the 2 s of hold the crop does not move; then it releases to the whole frame.
        let held = steps.filter { $0.t > 18.2 && $0.t < 19.9 }
        for h in held { XCTAssertEqual(h.crop, held[0].crop) }
        XCTAssertEqual(Double(held.last!.crop.midX), Double(held.first!.crop.midX), accuracy: 0.003)
        let released = steps.first { $0.t >= 25.9 }!
        XCTAssertEqual(released.crop, CGRect(x: 0, y: 0, width: 1, height: 1))
        // Back at 26: eased in, no snap on the first frames.
        let back = steps.first { $0.t >= 26.1 }!
        XCTAssertGreaterThan(Double(back.crop.width), 0.9)
        XCTAssertLessThan(Double(steps.last!.crop.width), 0.85)
    }

    // Spec: studio-recording R59.6
    func testAPassersByDoesNotPullTheCropAndNobodyBounces() {
        var f = FollowFraming(sourceSize: hd)
        var t = 0.0, n = 0
        var centres: [Double] = []
        while t < 20 {
            if n % 3 == 0 {
                // The presenter stays at 0.4; a person crosses the back of the room at 0.5 ... 0.9 (smaller).
                let other = 0.5 + min(0.4, max(0, (t - 6) * 0.1))
                f.ingest([person(x: 0.4, height: 0.5), person(x: other, height: 0.3)], at: t)
            }
            centres.append(Double(f.advance(to: t).midX))
            t += 1.0 / 30; n += 1
        }
        XCTAssertEqual(centres.last!, 0.4, accuracy: 0.03)
        XCTAssertLessThan(centres.dropFirst(120).map { abs($0 - 0.4) }.max()!, 0.03)
    }

    // Spec: studio-recording R59.6
    func testTurningItOffEasesOutAndNeverJumps() {
        var f = FollowFraming(sourceSize: hd)
        var t = 0.0, n = 0
        while t < 8 { if n % 3 == 0 { f.ingest([person(x: 0.3)], at: t) }; _ = f.advance(to: t); t += 1.0 / 30; n += 1 }
        let framed = f.crop
        XCTAssertLessThan(Double(framed.width), 0.9)
        f.release()
        var previous = framed
        var full = false
        for _ in 0..<(30 * 6) {
            let c = f.advance(to: t); t += 1.0 / 30
            XCTAssertLessThan(abs(Double(c.width - previous.width)), 0.04)
            XCTAssertLessThan(abs(Double(c.midX - previous.midX)), 0.04)
            previous = c
            if f.isFullFrame { full = true; break }
        }
        XCTAssertTrue(full)
        XCTAssertEqual(previous, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    // Spec: studio-recording R59.1
    func testZoomNeverGoesPastSevenTwentyPixelsOfRealPicture() {
        var f = FollowFraming(sourceSize: hd)
        var t = 0.0, n = 0
        while t < 10 { if n % 3 == 0 { f.ingest([person(x: 0.5, height: 0.15)], at: t) }; _ = f.advance(to: t); t += 1.0 / 30; n += 1 }
        XCTAssertGreaterThanOrEqual(Double(f.crop.height) * 1080, 720 - 1e-6)
    }

    // Spec: studio-recording R59.6 (a portrait phone keeps its own shape: R55 then draws it whole)
    func testAPortraitSourceKeepsItsShape() {
        let size = CGSize(width: 1080, height: 1920)
        var config = FollowFraming.Config(); config.outputAspect = Double(size.width / size.height)
        var f = FollowFraming(sourceSize: size, config: config)
        var t = 0.0, n = 0
        while t < 8 { if n % 3 == 0 { f.ingest([person(x: 0.3, height: 0.4)], at: t) }; _ = f.advance(to: t); t += 1.0 / 30; n += 1 }
        let c = f.crop
        XCTAssertEqual(Double(c.width * size.width / (c.height * size.height)), size.width / size.height, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(Double(c.height) * 1920, 720 - 1e-6)
    }

    // Spec: studio-recording R59.4
    func testCenterStageWhenTheCameraHasItElseOurCrop() {
        XCTAssertEqual(FollowMeRules.path(centerStageSupported: true), .centerStage)
        XCTAssertEqual(FollowMeRules.path(centerStageSupported: false), .vision)
    }

    // Spec: studio-recording R59.1
    func testTheSavedChoiceRoundTripsPerCamera() {
        var ids = FollowMeRules.decode("")
        XCTAssertTrue(ids.isEmpty)
        ids = FollowMeRules.setting("cam-A", on: true, in: ids)
        ids = FollowMeRules.setting("cam-B", on: true, in: ids)
        ids = FollowMeRules.setting("", on: true, in: ids)
        XCTAssertEqual(FollowMeRules.decode(FollowMeRules.encode(ids)), ["cam-A", "cam-B"])
        XCTAssertEqual(FollowMeRules.setting("cam-A", on: false, in: ids), ["cam-B"])
    }

    // Spec: studio-recording R59.2
    func testTheCropLandsInCoreImageCoordinates() {
        let extent = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        // The top-left quarter (top-left origin) is the top-left quarter of the picture: high y in Core Image.
        let r = FollowMeRules.pixelRect(crop: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), extent: extent)
        XCTAssertEqual(r, CGRect(x: 0, y: 540, width: 960, height: 540))
        XCTAssertEqual(FollowMeRules.pixelRect(crop: CGRect(x: 0, y: 0, width: 1, height: 1), extent: extent), extent)
        XCTAssertEqual(FollowMeRules.pixelRect(crop: CGRect(x: 2, y: 2, width: 0.1, height: 0.1), extent: extent), extent, "off the frame: whole frame")
    }

    // Spec: studio-recording R59.5
    func testTheCostLineComesOnceAfterOneHundredTwentyRuns() {
        var cost = FollowMeRules.Cost()
        var lines: [String] = []
        for _ in 0..<300 { if let l = cost.add(nanoseconds: 8_000_000, label: "main camera") { lines.append(l) } }
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("8.0 ms") && lines[0].contains("120 runs") && lines[0].contains("main camera"))
    }

    // Spec: studio-recording R59.7
    func testHomeSwitchCoversTheCamerasInUse() {
        XCTAssertEqual(FollowMeRules.camerasInUse(mode: .one, main: "a", second: "b", switchList: ["a", "b", "c"]), ["a"])
        XCTAssertEqual(FollowMeRules.camerasInUse(mode: .two, main: "a", second: "b", switchList: ["a"]), ["a", "b"])
        XCTAssertEqual(FollowMeRules.camerasInUse(mode: .auto, main: "a", second: "", switchList: ["c", "d", "e"]), ["c", "d"])
        XCTAssertEqual(FollowMeRules.camerasInUse(mode: .one, main: nil, second: "", switchList: []), [])
        // On only when every camera in use follows.
        XCTAssertTrue(FollowMeRules.homeIsOn(inUse: ["a", "b"], following: ["a", "b", "z"]))
        XCTAssertFalse(FollowMeRules.homeIsOn(inUse: ["a", "b"], following: ["a"]))
        XCTAssertFalse(FollowMeRules.homeIsOn(inUse: [], following: ["a"]))
    }
}
