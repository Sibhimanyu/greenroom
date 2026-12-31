import XCTest

// Spec: studio-recording R67, green screen or person finding, chosen by itself.
final class GreenScreenRulesTests: XCTestCase {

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

    // MARK: Found and lost (hysteresis)

    // Spec: studio-recording R67.1: within about a quarter of a second.
    func testFoundAfterThreeLooksThatSeeIt() {
        var watch = GreenScreenWatch()
        XCTAssertNil(watch.ingest(found: true, gone: false, now: 0))
        XCTAssertNil(watch.ingest(found: true, gone: false, now: 0.1))
        XCTAssertEqual(watch.ingest(found: true, gone: false, now: 0.2), .found)
        XCTAssertTrue(watch.isFound)
    }

    // Spec: studio-recording R67.1
    func testLostOnlyAfterASecondWithoutIt() {
        var watch = GreenScreenWatch.found
        XCTAssertNil(watch.ingest(found: false, gone: true, now: 0))
        XCTAssertNil(watch.ingest(found: false, gone: true, now: 0.5))
        XCTAssertNil(watch.ingest(found: false, gone: false, now: 0.8), "seen again: the second starts over")
        XCTAssertNil(watch.ingest(found: false, gone: true, now: 1.0))
        XCTAssertTrue(watch.isFound)
        XCTAssertEqual(watch.ingest(found: false, gone: true, now: 2.0), .lost)
        XCTAssertFalse(watch.isFound)
    }

    // Spec: studio-recording R67.1
    func testFlickerNeverToggles() {
        var watch = GreenScreenWatch()
        for t in 0..<20 { XCTAssertNil(watch.ingest(found: t % 3 < 2, gone: false, now: Double(t) * 0.1)) }
        XCTAssertFalse(watch.isFound)
        var on = GreenScreenWatch.found
        for t in 0..<40 { XCTAssertNil(on.ingest(found: false, gone: t % 5 < 4, now: Double(t) * 0.1)) }
        XCTAssertTrue(on.isFound)
    }

    // Spec: studio-recording R67.1
    func testResetForgetsEverything() {
        var watch = GreenScreenWatch.found
        watch.reset()
        XCTAssertFalse(watch.isFound)
        XCTAssertFalse(watch.looked)
    }

    func testAGateLetsOneThroughPerInterval() {
        var gate = IntervalGate()
        var runs = 0
        for frame in 0..<90 where gate.due(now: Double(frame) / 30, interval: GreenScreenRules.lookInterval) { runs += 1 }
        XCTAssertEqual(runs, 30)
        var every = IntervalGate()
        XCTAssertTrue((0..<10).allSatisfy { every.due(now: Double($0) / 30, interval: 0) })
    }

    // MARK: Shrinking a mask, and the note

    private func plane(_ w: Int, _ h: Int, _ f: (Int, Int) -> UInt8) -> GreenScreenRules.Plane {
        var p = GreenScreenRules.Plane(width: w, height: h)
        for y in 0..<h { for x in 0..<w { p[x, y] = f(x, y) } }
        return p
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

// studio-recording R67.9: does the screen fill the picture, and how the answer changes.
final class ScreenFillTests: XCTestCase {
    private typealias Plane = GreenScreenRules.Plane
    private let w = 192, h = 108

    /// true: screen green; false: a beige room, a person or a thing.
    private func picture(_ green: (Int, Int) -> Bool) -> [UInt8] {
        (0..<(w * h)).flatMap { i -> [UInt8] in green(i % w, i / w) ? [40, 180, 30, 255] : [150, 180, 200, 255] }
    }
    private func sitter(_ x: Int, _ y: Int) -> Bool { x >= 66 && x < 126 && y >= 30 }
    private lazy var mask = Plane(width: w, height: h, bytes: (0..<(w * h)).map { sitter($0 % w, $0 / w) ? 255 : 0 })
    private func around(_ pixels: [UInt8], _ person: Plane? = nil) -> Bool {
        GreenScreenRules.fillsAround(bgra: pixels, width: w, height: h, person: person ?? mask)
    }
    private func edges(_ pixels: [UInt8], _ share: Double = GreenScreenRules.edgeFillsAt) -> Bool {
        GreenScreenRules.fillsEdges(bgra: pixels, width: w, height: h, share: share)
    }

    func testAScreenThatFillsThePictureIsKnownAndAStripOfRoomIsNot() {
        let full = picture { !sitter($0, $1) }
        XCTAssertTrue(around(full) && edges(full))
        let strip = picture { x, y in x < 180 && !sitter(x, y) }
        XCTAssertFalse(around(strip))
        XCTAssertFalse(edges(strip, GreenScreenRules.edgeStaysAt))
        XCTAssertFalse(around(picture { _, _ in true }, Plane(width: w, height: h)), "nobody found says nothing")
    }

    func testAThingAwayFromThePersonKeepsItFromGoingPlainButNotFromStaying() {
        let holding = picture { x, y in !sitter(x, y) && !(x >= 150 && x < 175 && y >= 25 && y < 55) }
        XCTAssertFalse(around(holding), "it cannot be told from the room yet")
        XCTAssertTrue(edges(holding, GreenScreenRules.edgeStaysAt))
    }

    func testArmsAlongTheBottomAreNotTheRoom() {
        XCTAssertTrue(edges(picture { _, y in y < 80 }))
    }

    func testTheAnswerMustHoldAndAWobbleNeverChangesIt() {
        var fill = ScreenFill()
        for n in 0..<59 { XCTAssertFalse(fill.ingest(full: true, now: Double(n) / 30), "frame \(n)") }
        XCTAssertTrue(fill.ingest(full: true, now: 2))
        XCTAssertTrue(fill.plain)
        // Against it for 0.9 s, then for it again, over and over: nothing changes.
        for n in 61..<600 { XCTAssertFalse(fill.ingest(full: n % 30 == 0, now: Double(n) / 30), "frame \(n)") }
        XCTAssertFalse(fill.ingest(full: true, now: 20))
        XCTAssertFalse(fill.ingest(full: false, now: 21))
        XCTAssertTrue(fill.ingest(full: false, now: 22))
        XCTAssertFalse(fill.plain)
    }

    func testTheChangeIsFadedAndAGapIsNotAJump() {
        var fill = ScreenFill()
        _ = fill.ingest(full: true, now: 0); _ = fill.ingest(full: true, now: 2)
        XCTAssertEqual(fill.step(now: 2), 0)
        XCTAssertEqual(fill.step(now: 9), 0.2, accuracy: 0.001)
        XCTAssertTrue(fill.findsPerson, "still fading")
        for n in 1...30 { _ = fill.step(now: 9 + Double(n) / 30) }
        XCTAssertEqual(fill.level, 1)
        XCTAssertFalse(fill.findsPerson)
        _ = fill.ingest(full: false, now: 11); _ = fill.ingest(full: false, now: 12)
        XCTAssertTrue(fill.findsPerson, "at once, on the way back")
        XCTAssertGreaterThan(fill.step(now: 12), 0.7)
    }
}

// Night 3, speed: the mask arithmetic and the key's cube are byte for byte what they were.
final class GreenScreenSpeedTests: XCTestCase {
    private typealias Plane = GreenScreenRules.Plane

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state &*= 6364136223846793005; state &+= 1442695040888963407; return state ^ (state >> 29) }
    }

    /// Blocks and specks of every value, so edges, holes and the frame's border are all met.
    private func plane(_ w: Int, _ h: Int, base: UInt8, _ rng: inout Random) -> Plane {
        var p = Plane(width: w, height: h, fill: base)
        for _ in 0..<Int.random(in: 0...6, using: &rng) {
            let x0 = Int.random(in: 0..<w, using: &rng), y0 = Int.random(in: 0..<h, using: &rng)
            let value = [UInt8(0), 127, 128, 129, 200, 255].randomElement(using: &rng)!
            for y in y0..<min(h, y0 + Int.random(in: 1...h, using: &rng)) {
                for x in x0..<min(w, x0 + Int.random(in: 1...w, using: &rng)) { p[x, y] = value }
            }
        }
        for _ in 0..<Int.random(in: 0...(w * h / 10), using: &rng) {
            p.bytes[Int.random(in: 0..<(w * h), using: &rng)] = UInt8.random(in: 0...255, using: &rng)
        }
        return p
    }

    /// `eroded` as it was: a two-pass distance to the nearest dark pixel.
    private func erodedBefore(_ plane: Plane, radius: Int) -> Plane {
        let w = plane.width, h = plane.height
        guard w > 0, h > 0, radius > 0 else { return plane }
        var d = [Int32](repeating: Int32(Int16.max), count: w * h)
        for i in 0..<(w * h) where plane.bytes[i] <= 128 { d[i] = 0 }
        for y in 0..<h { for x in 0..<w {
            var m = d[y * w + x]
            if x > 0 { m = min(m, d[y * w + x - 1] + 1) }
            if y > 0 {
                m = min(m, d[(y - 1) * w + x] + 1)
                if x > 0 { m = min(m, d[(y - 1) * w + x - 1] + 1) }
                if x < w - 1 { m = min(m, d[(y - 1) * w + x + 1] + 1) }
            }
            d[y * w + x] = m
        } }
        for y in stride(from: h - 1, through: 0, by: -1) { for x in stride(from: w - 1, through: 0, by: -1) {
            var m = d[y * w + x]
            if x < w - 1 { m = min(m, d[y * w + x + 1] + 1) }
            if y < h - 1 {
                m = min(m, d[(y + 1) * w + x] + 1)
                if x < w - 1 { m = min(m, d[(y + 1) * w + x + 1] + 1) }
                if x > 0 { m = min(m, d[(y + 1) * w + x - 1] + 1) }
            }
            d[y * w + x] = m
        } }
        var out = Plane(width: w, height: h)
        for i in 0..<(w * h) where d[i] > Int32(radius) { out.bytes[i] = 255 }
        return out
    }

    func testErodedIsUnchanged() {
        var rng = Random(state: 7)
        for round in 0..<600 {
            let w = Int.random(in: 1...40, using: &rng), h = Int.random(in: 1...30, using: &rng)
            let p = plane(w, h, base: round % 2 == 0 ? 255 : 0, &rng)
            let radius = Int.random(in: 0...12, using: &rng)
            XCTAssertEqual(GreenScreenRules.eroded(p, radius: radius), erodedBefore(p, radius: radius), "round \(round)")
        }
    }

    /// The cube as it was made for each filter.
    private func cubeBefore() -> Data {
        let n = 64
        let similarity: Float = 0.4, smoothness: Float = 0.08, spill: Float = 0.1
        func cbcr(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float) {
            (-0.100644 * r - 0.338572 * g + 0.439216 * b + 0.501961,
             0.439216 * r - 0.398942 * g - 0.040274 * b + 0.501961)
        }
        let key = cbcr(0, 1, 0)
        var data = [Float](repeating: 0, count: n * n * n * 4)
        var i = 0
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let rf = Float(r) / Float(n - 1), gf = Float(g) / Float(n - 1), bf = Float(b) / Float(n - 1)
            let c = cbcr(rf, gf, bf)
            let dist = ((c.0 - key.0) * (c.0 - key.0) + (c.1 - key.1) * (c.1 - key.1)).squareRoot()
            let base = dist - similarity
            let alpha = powf(min(1, max(0, base / smoothness)), 1.5)
            let spillAmount = powf(min(1, max(0, base / spill)), 1.5)
            let grey = rf * 0.2126 + gf * 0.7152 + bf * 0.0722
            let nr = grey + (rf - grey) * spillAmount
            let ng = grey + (gf - grey) * spillAmount
            let nb = grey + (bf - grey) * spillAmount
            data[i] = nr * alpha; data[i + 1] = ng * alpha; data[i + 2] = nb * alpha; data[i + 3] = alpha
            i += 4
        } } }
        return data.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    func testTheSharedCubeIsUnchanged() {
        for _ in 0..<2 {
            let filter = GreenScreenKey.makeCube()
            XCTAssertEqual(filter?.value(forKey: "inputCubeData") as? Data, cubeBefore())
            XCTAssertEqual(filter?.value(forKey: "inputCubeDimension") as? Int, 64)
        }
    }
}
