import CoreImage
import CoreVideo
import XCTest

// Day 29: one owner for cutting you out. What is shown is the mask through `CameraEffects.softMask`, so that is what is read.
final class PersonMatteTests: XCTestCase {
    private let w = 640, h = 360
    private let context = CIContext()

    /// A green screen with a blue figure at `x`, lit at `light`; no screen: a brown room.
    private func frame(figureAt x: Int, screen: Bool = true, light: Double = 1) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<h { for px in 0..<w {
            let figure = abs(px - x) < 70 && y > 90
            let c: (Double, Double, Double) = figure ? (60, 70, 150) : screen ? (40, 160, 66) : (170, 140, 110)
            let i = y * row + px * 4
            base[i] = UInt8(c.2 * light); base[i + 1] = UInt8(c.1 * light); base[i + 2] = UInt8(c.0 * light); base[i + 3] = 255
        } }
        return buffer
    }

    private func shown(_ mask: CVPixelBuffer?, _ x: Int, _ y: Int) -> Int {
        guard let mask else { return 0 }
        let extent = CGRect(x: 0, y: 0, width: w, height: h)
        let soft = CameraEffects.softMask(CIImage(cvPixelBuffer: mask, options: [.colorSpace: NSNull()]), for: extent)
        var out = [UInt8](repeating: 0, count: 1)
        context.render(soft, toBitmap: &out, rowBytes: 1, bounds: CGRect(x: x, y: h - 1 - y, width: 1, height: 1), format: .R8, colorSpace: nil)
        return Int(out[0])
    }

    /// A phone's matte (no person finding), so the figure is the screen's to cut and nothing else.
    private func matte(memory: PersonMatte.Memory = .none) -> PersonMatte {
        PersonMatte(label: "Camera 1", cameraID: "test", findsPerson: false, memory: memory, log: { _ in })
    }

    private func run(_ m: PersonMatte, _ pictures: CVPixelBuffer, frames: ClosedRange<Int>) -> PersonMatte.Result {
        var r = m.matte(pictures, now: Double(frames.lowerBound) / 30)
        for n in frames.dropFirst() { r = m.matte(pictures, now: Double(n) / 30) }
        return r
    }

    func testAScreenIsFoundWithinHalfASecondAndCuts() {
        let m = matte()
        let r = run(m, frame(figureAt: 320), frames: 0...14)
        XCTAssertTrue(m.greenScreenInUse)
        XCTAssertEqual(r.way, .greenScreen)
        XCTAssertLessThan(shown(r.mask, 60, 60), 20, "screen")
        XCTAssertGreaterThan(shown(r.mask, 320, 240), 235, "figure")
    }

    func testAMovedPersonLeavesNothingBehindOnTheVeryNextFrame() {
        let m = matte()
        _ = run(m, frame(figureAt: 220), frames: 0...14)
        let r = m.matte(frame(figureAt: 420), now: 0.5)
        XCTAssertLessThan(shown(r.mask, 220, 240), 20, "no trail where they were")
        XCTAssertGreaterThan(shown(r.mask, 420, 240), 235)
    }

    func testTheLightDroppingChangesNothing() {
        let m = matte()
        _ = run(m, frame(figureAt: 320), frames: 0...14)
        let r = m.matte(frame(figureAt: 320, light: 0.55), now: 0.5)
        XCTAssertLessThan(shown(r.mask, 60, 60), 20)
        XCTAssertLessThan(shown(r.mask, 600, 330), 20)
        XCTAssertGreaterThan(shown(r.mask, 320, 240), 235)
    }

    func testARememberedScreenCutsFromTheFirstFrame() {
        var kept: ScreenModel.Key?
        let memory = PersonMatte.Memory(load: { _ in kept }, save: { _, key in kept = key })
        _ = run(matte(memory: memory), frame(figureAt: 320), frames: 0...14)
        XCTAssertNotNil(kept)
        let again = matte(memory: memory)
        let r = again.matte(frame(figureAt: 320), now: 100)
        XCTAssertTrue(again.greenScreenInUse)
        XCTAssertLessThan(shown(r.mask, 60, 60), 20)
    }

    func testAScreenTakenAwayIsForgottenAfterASecond() {
        var kept: ScreenModel.Key?
        let m = matte(memory: .init(load: { _ in kept }, save: { _, key in kept = key }))
        _ = run(m, frame(figureAt: 320), frames: 0...14)
        _ = run(m, frame(figureAt: 320, screen: false), frames: 15...60)
        XCTAssertFalse(m.greenScreenInUse)
        XCTAssertNil(kept)
        XCTAssertNil(m.matte(frame(figureAt: 320, screen: false), now: 3).mask, "a phone without a screen has no mask")
    }

    /// Person finding's mask is this frame's: nothing of where the person was a frame ago (the picture is one of the
    /// repository's own, never anybody's camera).
    func testPersonFindingDoesNotTrail() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/Resources/rooms-p3.jpg")
        let picture = try XCTUnwrap(CIImage(contentsOf: path))
        func shifted(_ dx: CGFloat) -> CVPixelBuffer {
            let extent = CGRect(x: 0, y: 0, width: 1280, height: 720)
            let s = 1280 / picture.extent.width
            let image = picture.transformed(by: CGAffineTransform(scaleX: s, y: s)).clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: dx, y: 0)).cropped(to: extent)
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
            context.render(image, to: made!)
            return made!
        }
        func person(_ mask: CVPixelBuffer?) throws -> [Bool] {
            let plane = try XCTUnwrap(mask.flatMap(PersonMatte.plane(from:)))
            return plane.bytes.map { $0 > 128 }
        }
        let m = PersonMatte(label: "Camera 1", cameraID: "test", memory: .none, log: { _ in })
        let here = shifted(0), there = shifted(-260)
        // Alone, from a matte that saw nothing else: what "there" looks like.
        let alone = try person(PersonMatte(label: "Camera 1", cameraID: "test", memory: .none, log: { _ in }).matte(there, now: 0).mask)
        var first = try person(m.matte(here, now: 0).mask)
        for n in 1...5 { first = try person(m.matte(here, now: Double(n) / 30).mask) }
        let after = try person(m.matte(there, now: 0.5).mask)
        let found = alone.filter { $0 }.count
        XCTAssertGreaterThan(found, 20_000, "a person is found at all")
        let differs = zip(after, alone).filter { $0 != $1 }.count
        XCTAssertLessThan(Double(differs) / Double(found), 0.02, "the frame after a jump looks as if it were the first")
        let left = zip(zip(after, alone), first).filter { $0.0.0 && !$0.0.1 && $0.1 }.count
        XCTAssertLessThan(Double(left) / Double(found), 0.01, "nothing left where they were")
    }

    /// Day 31: 30 frames a second look for the person 15 times, each frame between has a mask, and a restart looks at once.
    func testThePersonIsLookedForAtMostFifteenTimesASecond() {
        let camera = Camera()
        camera.matte.clock = { 0 }   // a busy Mac is no slow look
        camera.show(drawn(Scene(screen: 0..<0)), seconds: 2) { XCTAssertNotNil($0.mask) }
        XCTAssertEqual(camera.finder.asked, 30)
        camera.matte.reset()
        camera.show(drawn(Scene(screen: 0..<0)), seconds: 1.0 / 30)
        XCTAssertEqual(camera.finder.asked, 31)
    }

    /// A look that takes over 20 ms is had 10 times a second, and every frame still has a mask.
    func testASlowLookIsHadTenTimesASecond() {
        let camera = Camera()
        var time = 0.0
        camera.matte.clock = { time += 0.03; return time }
        camera.show(drawn(Scene(screen: 0..<0)), seconds: 2) { XCTAssertNotNil($0.mask) }
        XCTAssertEqual(camera.finder.asked, 20)
    }

    // MARK: Plain removal (studio-recording R67.9)

    /// What a made-up frame holds besides the screen and the figure.
    private struct Scene {
        var screen = 0..<640
        /// A thing held up, far from the body.
        var held = false
        /// A print of the screen's green on the figure's shirt.
        var print = false
    }

    private func drawn(_ s: Scene) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<h { for x in 0..<w {
            var c: (UInt8, UInt8, UInt8) = s.screen.contains(x) ? (40, 160, 66) : (170, 140, 110)
            if Self.figure(x, y) { c = s.print && abs(x - 320) < 20 && y >= 220 && y < 260 ? (40, 160, 66) : (60, 70, 150) }
            if s.held && x >= 520 && x < 575 && y >= 90 && y < 150 { c = (190, 40, 40) }
            let i = y * row + x * 4
            base[i] = c.2; base[i + 1] = c.1; base[i + 2] = c.0; base[i + 3] = 255
        } }
        return buffer
    }

    private static func figure(_ x: Int, _ y: Int) -> Bool { abs(x - 320) < 70 && y > 90 }

    /// Person finding that knows the made-up figure (never the thing it holds), and how often it was asked.
    private final class Finder: PersonFinding {
        private(set) var asked = 0, resets = 0
        func reset() { resets += 1 }
        func find(_ frame: CVPixelBuffer) -> CVPixelBuffer? {
            asked += 1
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_OneComponent8,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
            let buffer = made!
            CVPixelBufferLockBaseAddress(buffer, [])
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
            for y in 0..<180 { for x in 0..<320 { base[y * row + x] = PersonMatteTests.figure(x * 2, y * 2) ? 255 : 0 } }
            return buffer
        }
    }

    /// A camera at 30 frames a second over made-up scenes.
    private final class Camera {
        let finder = Finder()
        private(set) var lines: [String] = []
        private(set) var matte: PersonMatte!
        private var n = 0
        init() {
            matte = PersonMatte(label: "Camera 1", cameraID: "test", finder: finder, memory: .none,
                                log: { [unowned self] in self.lines.append($0) })
            matte.clock = { 0 }   // a busy Mac is no slow look
        }
        @discardableResult
        func show(_ picture: CVPixelBuffer, seconds: Double, each: ((PersonMatte.Result) -> Void)? = nil) -> PersonMatte.Result {
            var last: PersonMatte.Result!
            for _ in 0..<max(1, Int((seconds * 30).rounded())) {
                last = matte.matte(picture, now: 10 + Double(n) / 30)
                n += 1
                each?(last)
            }
            return last
        }
        /// How often it went plain or came back.
        var changes: Int { lines.filter { $0.contains("fills the picture") }.count }
    }

    func testAScreenThatFillsThePictureKeepsAThingHeldFarFromTheBody() {
        let camera = Camera()
        let before = camera.show(drawn(Scene()), seconds: 1)
        XCTAssertFalse(camera.matte.removingPlainly, "two seconds, not one")
        XCTAssertLessThan(shown(camera.show(drawn(Scene(held: true)), seconds: 0.2).mask, 547, 120), 20, "not plain yet: cut away")
        XCTAssertEqual(before.way, .greenScreen)
        camera.show(drawn(Scene()), seconds: 3)
        XCTAssertTrue(camera.matte.removingPlainly)
        let asked = camera.finder.asked
        let r = camera.show(drawn(Scene(held: true)), seconds: 2)
        XCTAssertGreaterThan(shown(r.mask, 547, 120), 235, "the thing")
        XCTAssertGreaterThan(shown(r.mask, 320, 240), 235, "the figure")
        XCTAssertLessThan(shown(r.mask, 60, 60), 20, "screen")
        XCTAssertLessThan(shown(r.mask, 450, 120), 20, "screen between them")
        XCTAssertEqual(camera.finder.asked, asked, "nobody is looked for")
        XCTAssertTrue(camera.matte.removingPlainly)
    }

    func testAScreenThatFillsOnlyPartIsAsBefore() {
        let camera = Camera()
        var frames = 0
        let r = camera.show(drawn(Scene(screen: 100..<540, held: true)), seconds: 4) { _ in frames += 1 }
        XCTAssertFalse(camera.matte.removingPlainly)
        XCTAssertEqual(camera.finder.asked, frames / 2, "person finding still helps, at 15 a second")
        XCTAssertEqual(r.way, .greenScreen)
        XCTAssertLessThan(shown(r.mask, 30, 60), 20, "the room beside the screen")
        XCTAssertGreaterThan(shown(r.mask, 320, 240), 235)
    }

    func testTheChangeFadesAndTheRoomShowingBringsPersonFindingBackOnThatFrame() {
        let camera = Camera()
        let print = drawn(Scene(print: true))
        var values: [Int] = []
        camera.show(print, seconds: 4) { values.append(self.shown($0.mask, 320, 240)) }
        XCTAssertTrue(camera.matte.removingPlainly)
        // Green on the shirt: filled while person finding helps, see-through when plain (as the owner accepted).
        XCTAssertGreaterThan(values[30], 235)
        XCTAssertLessThan(values.last!, 20)
        XCTAssertLessThan(zip(values, values.dropFirst()).map { abs($0 - $1) }.max()!, 60, "no jump: \(values)")
        values = []
        let asked = camera.finder.asked, resets = camera.finder.resets
        camera.show(drawn(Scene(screen: 0..<560, print: true)), seconds: 3) { values.append(self.shown($0.mask, 320, 240)) }
        XCTAssertFalse(camera.matte.removingPlainly)
        XCTAssertGreaterThan(camera.finder.asked, asked)
        XCTAssertEqual(camera.finder.resets, resets + 1, "a fresh memory of who is the main person")
        XCTAssertGreaterThan(values.last!, 235)
        XCTAssertLessThan(zip(values, values.dropFirst()).map { abs($0 - $1) }.max()!, 60, "no jump back: \(values)")
    }

    func testAScreenGoneWhilePlainHasAMaskOnEveryFrame() {
        let camera = Camera()
        camera.show(drawn(Scene()), seconds: 4)
        camera.show(drawn(Scene(screen: 0..<0)), seconds: 3) { r in XCTAssertGreaterThan(self.shown(r.mask, 320, 240), 235) }
        XCTAssertFalse(camera.matte.greenScreenInUse)
        XCTAssertFalse(camera.matte.removingPlainly)
    }

    func testACoverageThatWobblesAroundTheLimitDoesNotFlick() {
        let camera = Camera()
        // A strip of room 3, then 8 pixels wide: either side of going plain, both inside staying plain.
        let narrow = drawn(Scene(screen: 0..<637)), wider = drawn(Scene(screen: 0..<632))
        camera.show(drawn(Scene()), seconds: 4)
        for _ in 0..<6 { camera.show(narrow, seconds: 1.5); camera.show(wider, seconds: 1.5) }
        XCTAssertTrue(camera.matte.removingPlainly)
        XCTAssertEqual(camera.changes, 1)
        // Past the limit for staying, and back: it comes back once, and a strip too wide to go plain stays guarded.
        for _ in 0..<6 { camera.show(drawn(Scene(screen: 0..<624)), seconds: 1.5); camera.show(wider, seconds: 1.5) }
        XCTAssertFalse(camera.matte.removingPlainly)
        XCTAssertEqual(camera.changes, 2)
    }

    /// Pictures of a made-up frame to look at: only when asked (`D30_GREEN_OUT`).
    func testPicturesOfPlainRemoval() throws {
        guard let out = ProcessInfo.processInfo.environment["D30_GREEN_OUT"] else { return }
        let camera = Camera()
        let scene = drawn(Scene(held: true))
        try write(scene, nil, "\(out)/frame.png")
        let before = camera.show(scene, seconds: 1)
        try write(before.picture, before.mask, "\(out)/before-guarded.png")
        camera.show(drawn(Scene()), seconds: 3)
        let after = camera.show(scene, seconds: 1)
        try write(after.picture, after.mask, "\(out)/after-plain.png")
    }

    /// The cutout over a checkerboard (the frame itself without a mask).
    private func write(_ picture: CVPixelBuffer, _ mask: CVPixelBuffer?, _ path: String) throws {
        let cam = CIImage(cvPixelBuffer: picture)
        var image = cam
        if let mask {
            let checker = CIFilter(name: "CICheckerboardGenerator", parameters: [
                "inputColor0": CIColor(red: 0.85, green: 0.85, blue: 0.85), "inputColor1": CIColor(red: 0.6, green: 0.6, blue: 0.6),
                "inputWidth": 20])!.outputImage!.cropped(to: cam.extent)
            image = CameraEffects.cutout(cam, maskBuffer: mask).composited(over: checker)
        }
        try context.writePNGRepresentation(of: image, to: URL(fileURLWithPath: path), format: .RGBA8,
                                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
}
