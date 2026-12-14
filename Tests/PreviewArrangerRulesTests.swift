import XCTest

// Spec: studio-recording R61.5, which box and which handle is under the pointer on the live preview.
final class PreviewArrangerRulesTests: XCTestCase {
    private typealias R = PreviewArrangerRules
    private let size = CGSize(width: 1600, height: 900)
    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> UnitRect { UnitRect(x: x, y: y, w: w, h: h) }
    private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * 1600, y: y * 900) }

    // Spec: studio-recording R61.5
    func testThePointerInsideABoxMovesIt() {
        let items = [(id: "a", rect: rect(0.1, 0.1, 0.5, 0.5))]
        XCTAssertEqual(R.hit(at: pt(0.35, 0.35), items: items, size: size), .move("a"))
    }

    // Spec: studio-recording R61.5
    func testOutsideEveryBoxHitsNothing() {
        let items = [(id: "a", rect: rect(0.1, 0.1, 0.3, 0.3))]
        XCTAssertNil(R.hit(at: pt(0.8, 0.8), items: items, size: size))
        XCTAssertNil(R.hit(at: pt(0.5, 0.5), items: [], size: size))
    }

    // Spec: studio-recording R61.5
    func testTheTopmostBoxUnderThePointerWins() {
        let items = [(id: "screen", rect: rect(0, 0, 1, 1)), (id: "cam", rect: rect(0.6, 0.6, 0.3, 0.3))]
        XCTAssertEqual(R.hit(at: pt(0.75, 0.75), items: items, size: size), .move("cam"))
        XCTAssertEqual(R.hit(at: pt(0.3, 0.3), items: items, size: size), .move("screen"))
    }

    // Spec: studio-recording R61.5
    func testFourCornersAndFourEdgesAreHandles() {
        let items = [(id: "a", rect: rect(0.2, 0.2, 0.6, 0.6))]
        let cases: [(Double, Double, ShotHandle)] = [
            (0.2, 0.2, .topLeft), (0.8, 0.2, .topRight), (0.8, 0.8, .bottomRight), (0.2, 0.8, .bottomLeft),
            (0.5, 0.2, .top), (0.5, 0.8, .bottom), (0.2, 0.5, .left), (0.8, 0.5, .right),
        ]
        for (x, y, h) in cases {
            XCTAssertEqual(R.hit(at: pt(x, y), items: items, size: size), .resize("a", h), "\(h)")
        }
        XCTAssertEqual(Set(cases.map { $0.2 }), Set(ShotHandle.allCases))
    }

    // Spec: studio-recording R61.5
    func testAHandleReachesJustOutsideTheBoxToo() {
        let items = [(id: "a", rect: rect(0.2, 0.2, 0.6, 0.6))]
        let justOutside = CGPoint(x: 0.2 * 1600 - 4, y: 0.5 * 900)
        XCTAssertEqual(R.hit(at: justOutside, items: items, size: size), .resize("a", .left))
        let tooFar = CGPoint(x: 0.2 * 1600 - R.handleZone, y: 0.5 * 900)
        XCTAssertNil(R.hit(at: tooFar, items: items, size: size))
    }

    // Spec: studio-recording R61.5
    func testATinyBoxKeepsAMiddleToMove() {
        let f = CGRect(x: 100, y: 100, width: 30, height: 30)
        XCTAssertLessThan(R.zone(for: f), R.handleZone)
        XCTAssertNil(R.handle(at: CGPoint(x: 115, y: 115), in: f, zone: R.zone(for: f)))
        XCTAssertEqual(R.handle(at: CGPoint(x: 100, y: 100), in: f, zone: R.zone(for: f)), .topLeft)
        let items = [(id: "t", rect: rect(0.3, 0.3, 30.0 / 1600, 30.0 / 900))]
        XCTAssertEqual(R.hit(at: pt(0.3 + 15.0 / 1600, 0.3 + 15.0 / 900), items: items, size: size), .move("t"))
    }

    // Spec: studio-recording R61.5
    func testAHigherBoxCoversTheHandleOfOneBelow() {
        let items = [(id: "low", rect: rect(0.1, 0.1, 0.4, 0.4)), (id: "high", rect: rect(0.3, 0.3, 0.4, 0.4))]
        // The low box's bottom-right corner sits inside the high box.
        XCTAssertEqual(R.hit(at: pt(0.5, 0.5), items: items, size: size), .move("high"))
    }

    // Spec: studio-recording R61.5
    func testTheSnapThresholdIsEightPointsOfTheLongSide() {
        XCTAssertEqual(R.threshold(for: size), 8.0 / 1600, accuracy: 1e-12)
        XCTAssertEqual(R.threshold(for: .zero), 8, accuracy: 1e-12)
    }

    // Spec: studio-recording R61.5
    func testHitRegionsCoverTheBoxesAndTheirHandleZones() {
        let regions = R.hitRegions(items: [(id: "a", rect: rect(0.2, 0.2, 0.6, 0.6))], size: size)
        XCTAssertEqual(regions.count, 1)
        let f = R.frame(of: rect(0.2, 0.2, 0.6, 0.6), in: size)
        XCTAssertTrue(regions[0].contains(CGPoint(x: f.minX - R.handleZone / 2 + 1, y: f.midY)))
        XCTAssertFalse(regions[0].contains(CGPoint(x: f.minX - R.handleZone, y: f.midY)))
    }

    // Spec: studio-recording R61.5
    func testFrameScalesUnitsToTheViewAndHandlePointsAreOnTheFrame() {
        let f = R.frame(of: rect(0.25, 0.5, 0.5, 0.25), in: size)
        XCTAssertEqual(f, CGRect(x: 400, y: 450, width: 800, height: 225))
        XCTAssertEqual(R.point(of: .topLeft, in: f), CGPoint(x: 400, y: 450))
        XCTAssertEqual(R.point(of: .bottomRight, in: f), CGPoint(x: 1200, y: 675))
        XCTAssertEqual(R.point(of: .top, in: f), CGPoint(x: 800, y: 450))
        XCTAssertEqual(R.point(of: .left, in: f), CGPoint(x: 400, y: 562.5))
    }
}
