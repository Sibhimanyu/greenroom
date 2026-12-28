import XCTest

/// A made-up screen: "words" of dark blocks on white, the same for the same seed, under a header and beside a
/// sidebar every page shares.
struct LabTestPage {
    static let width = 480, height = 270

    static func grid(_ seed: Int, scroll: Int = 0, chrome: Bool = true) -> LabLumaGrid {
        var pixels = [UInt8](repeating: 250, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                if chrome, y < 24 { pixels[y * width + x] = (x / 30) % 3 == 0 && y > 8 && y < 16 ? 40 : 200; continue }
                if chrome, x < 90 { pixels[y * width + x] = (y / 8) % 3 == 0 && x > 10 && x < 70 ? 60 : 230; continue }
                // Lines 16 cells apart, words 24 wide, which are there or not by a hash of where on the page they are.
                let row = y + scroll, line = row / 16, word = x / 24
                if row % 16 < 7, x % 24 < 20, hash(seed, line, word) % 5 < 3 {
                    pixels[y * width + x] = UInt8(30 + hash(seed, line, word) % 90)
                }
            }
        }
        return LabLumaGrid(width: width, height: height, pixels: pixels)
    }

    static func hash(_ a: Int, _ b: Int, _ c: Int) -> Int {
        var h = UInt64(truncatingIfNeeded: a &* 73_856_093) ^ UInt64(truncatingIfNeeded: b &* 19_349_663) ^ UInt64(truncatingIfNeeded: c &* 83_492_791)
        h ^= h >> 13
        h &*= 0x9E37_79B9_7F4A_7C15
        return Int(h >> 40)
    }

    static func fill(_ grid: LabLumaGrid, _ xs: Range<Int>, _ ys: Range<Int>, _ value: UInt8) -> LabLumaGrid {
        var g = grid
        for y in ys { for x in xs { g.pixels[y * g.width + x] = value } }
        return g
    }
}

/// Feeds a builder a picture every 200 ms.
private struct Reel {
    var builder = LabScreenBuilder()
    var t = 0

    mutating func show(_ ms: Int, _ grid: (Int) -> LabLumaGrid) {
        let end = t + ms
        while t < end { builder.add(grid(t), atMs: t); t += LabScreenRules.sampleMs }
    }

    mutating func show(_ ms: Int, _ grid: LabLumaGrid) { show(ms) { _ in grid } }
    func finish() -> (screens: [LabScreen], visits: [LabScreenVisit]) { builder.finish(endMs: t) }
}

final class LabScreenRulesTests: XCTestCase {
    private let a = LabTestPage.grid(1), b = LabTestPage.grid(2), c = LabTestPage.grid(3)

    func testPagesSharingHeaderAndSidebarStayDifferentAndComeBackWithTheirId() {
        var reel = Reel()
        reel.show(2000, a); reel.show(2000, b); reel.show(2000, a); reel.show(2000, c); reel.show(2000, b)
        let found = reel.finish()
        XCTAssertEqual(found.screens.map(\.id), [1, 2, 3])
        XCTAssertEqual(found.visits.map(\.screen), [1, 2, 1, 3, 2])
        XCTAssertEqual(found.visits.map(\.startMs), [0, 2000, 4000, 6000, 8000])
        XCTAssertEqual(found.visits.map(\.endMs), [2000, 4000, 6000, 8000, 10000], "end to end")
        XCTAssertTrue(found.screens.allSatisfy { $0.scrollOf == nil })
        XCTAssertTrue((2000..<4000).contains(found.screens[1].stillMs), "a settled moment of it")
    }

    func testPointerCaretSpinnerHoverAndMenuAreNotScreens() {
        var reel = Reel()
        reel.show(2000, a)
        reel.show(2000) { t in LabTestPage.fill(a, (100 + t / 20)..<(105 + t / 20), 100..<108, 0) }      // pointer on the move
        reel.show(2000) { t in LabTestPage.fill(a, 200..<201, 100..<106, (t / 600) % 2 == 0 ? 0 : 250) } // caret
        reel.show(2000) { t in LabTestPage.fill(a, 300..<312, 50..<62, UInt8((t / 200) % 8 * 30)) }      // spinner
        reel.show(1000, LabTestPage.fill(a, 160..<220, 80..<94, 190))                                    // hover
        reel.show(1500, LabTestPage.fill(a, 370..<450, 28..<120, 245))                                   // menu
        reel.show(1000, a)
        let found = reel.finish()
        XCTAssertEqual(found.screens.count, 1)
        XCTAssertEqual(found.visits.count, 1)
    }

    func testAVideoInsideAPageIsNotAScreen() {
        var reel = Reel()
        reel.show(2000, a)
        reel.show(10_000) { t in
            var g = LabTestPage.fill(a, 250..<430, 100..<210, 40)
            let x = 260 + (t / 7) % 120
            g = LabTestPage.fill(g, x..<(x + 40), 120..<180, 220)
            return g
        }
        reel.show(2000, a)
        XCTAssertEqual(reel.finish().screens.count, 1)
    }

    func testADialogOverADimmedPageStaysAndALargeModalDoesNot() {
        let dimmed = LabLumaGrid(width: a.width, height: a.height, pixels: a.pixels.map { UInt8(Double($0) * 0.6) })
        var small = Reel()
        small.show(2000, a); small.show(2000, LabTestPage.fill(dimmed, 180..<300, 100..<170, 255)); small.show(2000, a)
        XCTAssertEqual(small.finish().screens.count, 1)
        var large = Reel()
        large.show(2000, a); large.show(2000, LabTestPage.fill(dimmed, 60..<420, 30..<250, 255)); large.show(2000, a)
        let found = large.finish()
        XCTAssertEqual(found.visits.map(\.screen), [1, 2, 1])
    }

    func testATransitionUnderSevenHundredMsBelongsToANeighbour() {
        var reel = Reel()
        reel.show(2000, a); reel.show(400, c); reel.show(2000, b)
        let found = reel.finish()
        XCTAssertEqual(found.screens.count, 2)
        XCTAssertEqual(found.visits.map(\.screen), [1, 2])
        XCTAssertEqual(found.visits[0].endMs, found.visits[1].startMs)
    }

    func testASmallScrollStaysAFarOneIsAPartOfThePageAndScrollingBackReturns() {
        func page(_ scroll: Int) -> LabLumaGrid { LabTestPage.grid(1, scroll: scroll) }
        var reel = Reel()
        reel.show(2000, page(0))
        reel.show(2000, page(24))                                  // under 15% of 270
        reel.show(1000) { t in page(24 + (t - 4000) / 200 * 24) }  // on to 120
        reel.show(2000, page(150))
        reel.show(1000) { t in page(150 + (t - 7000) / 200 * 30) } // on to 270
        reel.show(2000, page(300))
        reel.show(2000, page(150))
        reel.show(800) { t in page(150 - (t - 11_000) / 200 * 40) }
        reel.show(2000, page(0))
        let found = reel.finish()
        XCTAssertEqual(found.screens.map(\.scrollOf), [nil, 1, 1], "always the page, never a chain")
        XCTAssertEqual(found.visits.map(\.screen), [1, 2, 3, 2, 1])
    }

    func testScrollingWithoutStoppingMakesNoScreenPerPicture() {
        var reel = Reel()
        reel.show(2000, a)
        reel.show(6000) { t in LabTestPage.grid(1, scroll: (t - 2000) / 200 * 20) }
        reel.show(2000, LabTestPage.grid(1, scroll: 580))
        XCTAssertLessThanOrEqual(reel.finish().screens.count, 2)
    }

    func testTheShiftOfAScrolledPageIsFoundAndAnotherPageIsNoShift() {
        let was = LabTestPage.grid(1).shrunk(5, 1)
        XCTAssertEqual(LabScreenRules.shift(from: was, to: LabTestPage.grid(1, scroll: 53).shrunk(5, 1)), 53)
        XCTAssertEqual(LabScreenRules.shift(from: LabTestPage.grid(1, scroll: 53).shrunk(5, 1), to: was), -53)
        XCTAssertNil(LabScreenRules.shift(from: was, to: b.shrunk(5, 1)))
        XCTAssertNil(LabScreenRules.shift(from: was, to: was))
    }

    func testAVideoOverTheWholeScreenIsOneScreenNotHundreds() {
        var reel = Reel()
        reel.show(2000, a)
        reel.show(60_000) { t in LabTestPage.grid(100 + t / 200, chrome: false) }
        reel.show(5000, b)
        let found = reel.finish()
        XCTAssertLessThanOrEqual(found.screens.count, 4)
        XCTAssertEqual(found.visits.last?.screen, found.screens.count)
        XCTAssertGreaterThanOrEqual(found.visits.last?.startMs ?? 0, 61_000)
    }

    func testTheNumberOfScreensIsCapped() {
        var reel = Reel()
        for i in 0..<90 { reel.show(1200, LabTestPage.grid(10 + i, chrome: false)) }
        XCTAssertEqual(reel.finish().screens.count, LabScreenRules.maxScreens)
    }

    func testNothingAndATakeShorterThanAVisit() {
        XCTAssertTrue(LabScreenBuilder().finish(endMs: 1000).screens.isEmpty)
        var reel = Reel()
        reel.show(400, a)
        let found = reel.finish()
        XCTAssertEqual(found.screens.count, 1)
        XCTAssertEqual(found.visits, [LabScreenVisit(screen: 1, startMs: 0, endMs: 400)])
    }
}
