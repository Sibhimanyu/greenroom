import XCTest

// Day 29: what is known about a green screen. Looked for round the person, not across the whole picture.
final class ScreenModelTests: XCTestCase {
    private typealias Plane = GreenScreenRules.Plane
    private let w = 192, h = 108
    private let green: (UInt8, UInt8, UInt8) = (40, 158, 66), room: (UInt8, UInt8, UInt8) = (170, 140, 110)
    private let shirt: (UInt8, UInt8, UInt8) = (60, 70, 140)

    private func bgra(_ fill: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
        var out = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let c = fill(x, y), i = (y * w + x) * 4
            out[i] = c.2; out[i + 1] = c.1; out[i + 2] = c.0
        } }
        return out
    }

    /// A person in the middle: a head and shoulders that fill the lower part.
    private func inPerson(_ x: Int, _ y: Int) -> Bool {
        (abs(x - 96) < 18 && y >= 30) || (abs(x - 96) < 60 && y >= 70)
    }
    private lazy var person: Plane = {
        var p = Plane(width: w, height: h)
        for y in 0..<h { for x in 0..<w where inPerson(x, y) { p[x, y] = 255 } }
        return p
    }()

    private func scene(screen: ClosedRange<Int> = 0...191, extra: ((Int, Int) -> (UInt8, UInt8, UInt8)?)? = nil) -> [UInt8] {
        bgra { x, y in
            if let c = extra?(x, y) { return c }
            if self.inPerson(x, y) { return self.shirt }
            return screen.contains(x) ? self.green : self.room
        }
    }

    func testAScreenBehindThePersonIsFound() {
        let look = ScreenModel.look(bgra: scene(), width: w, height: h, person: person)
        XCTAssertTrue(look.found)
    }

    func testAScreenNarrowerThanThePictureIsFound() {
        // Half the frame, the middle only: across the whole picture it is under 60%.
        let look = ScreenModel.look(bgra: scene(screen: 48...144), width: w, height: h, person: person)
        XCTAssertTrue(look.found, "share \(look.share)")
    }

    func testAPlainRoomAndAPlantAreNoScreen() {
        XCTAssertFalse(ScreenModel.look(bgra: scene(screen: 0...0), width: w, height: h, person: person).found)
        // A plant beside the person: green, but little of what is round them.
        let plant = scene(screen: 0...0) { x, y in x > 160 && y > 60 ? self.green : nil }
        XCTAssertFalse(ScreenModel.look(bgra: plant, width: w, height: h, person: person).found)
    }

    func testBeyondTheScreensEdgesNothingIsLeftToTheKey() {
        let small = scene(screen: 48...144)
        var model = ScreenModel(key: ScreenModel.look(bgra: small, width: w, height: h, person: person).key!)
        let flags = model.update(bgra: small, width: w, height: h, person: person)
        func reach(_ x: Int, _ y: Int) -> UInt8 { flags.bytes[(y * w + x) * 4] }
        XCTAssertEqual(reach(10, 20), 0, "the room beside the screen is person finding's")
        XCTAssertEqual(reach(180, 90), 0)
        XCTAssertEqual(reach(60, 20), 255, "the screen")
        XCTAssertEqual(reach(96, 50), 255, "the person in front of it")
    }

    func testAGreenPrintOnAShirtIsFilledAndAGapByTheArmIsNot() {
        // A patch of screen colour closed in by the person, and a patch of it between the arm and the body: the person
        // finding says the second is not the person.
        var mask = person
        for y in 74..<84 { for x in 60..<70 { mask[x, y] = 0 } }
        let pixels = scene { x, y in
            if x >= 100 && x < 108 && y >= 80 && y < 88 { return self.green }
            if x >= 60 && x < 70 && y >= 74 && y < 84 { return self.green }
            return nil
        }
        var model = ScreenModel(key: ScreenModel.look(bgra: scene(), width: w, height: h, person: person).key!)
        let flags = model.update(bgra: pixels, width: w, height: h, person: mask)
        func hole(_ x: Int, _ y: Int) -> UInt8 { flags.bytes[(y * w + x) * 4 + 1] }
        XCTAssertEqual(hole(104, 84), 255, "the print")
        XCTAssertEqual(hole(65, 79), 0, "the gap shows through")
        XCTAssertEqual(hole(10, 10), 0, "the open screen")
    }

    func testARememberedScreenIsMatchedByItsColour() {
        let key = ScreenModel.look(bgra: scene(), width: w, height: h, person: person).key!
        let dimmed = bgra { x, y in self.inPerson(x, y) ? self.shirt : (24, 95, 40) }
        XCTAssertGreaterThan(ScreenModel.look(bgra: dimmed, width: w, height: h, person: nil, known: key).share,
                             GreenScreenRules.rememberedAt, "the same screen in less light")
        XCTAssertLessThan(ScreenModel.look(bgra: scene(screen: 0...0), width: w, height: h, person: person, known: key).share,
                          GreenScreenRules.lostAt)
    }

    func testDilatingGrowsByTheRadius() {
        var p = Plane(width: 20, height: 20)
        p[10, 10] = 255
        let grown = ScreenModel.dilated(p, radius: 2)
        XCTAssertEqual(grown[8, 8], 255)
        XCTAssertEqual(grown[12, 12], 255)
        XCTAssertEqual(grown[13, 10], 0)
    }
}
