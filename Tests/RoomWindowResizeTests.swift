import XCTest

/// The edges and corners of a popped-out window.
final class RoomWindowResizeTests: XCTestCase {
    private typealias Side = RoomWindowResizeRules.Side
    private let size = CGSize(width: 300, height: 400)

    private func side(_ x: CGFloat, _ y: CGFloat) -> Side? {
        RoomWindowResizeRules.side(at: CGPoint(x: x, y: y), in: size)
    }

    func testEachSideAndEachCornerIsItsOwn() {
        XCTAssertEqual(side(2, 200), .left)
        XCTAssertEqual(side(297, 200), .right)
        XCTAssertEqual(side(150, 3), .bottom)
        XCTAssertEqual(side(150, 397), .top)
        XCTAssertEqual(side(12, 12), [.left, .bottom])
        XCTAssertEqual(side(290, 12), [.right, .bottom])
        XCTAssertEqual(side(12, 390), [.left, .top])
        XCTAssertEqual(side(290, 390), [.right, .top])
    }

    func testInsideAndOutsideAreNoEdge() {
        XCTAssertNil(side(150, 200))
        XCTAssertNil(side(10, 200), "a corner reaches further than a side")
        XCTAssertNil(side(269, 371), "Close")
        XCTAssertNil(side(-1, 200))
        XCTAssertNil(side(150, 401))
    }

    func testTheOppositeSideStaysWhereItIs() {
        let start = CGRect(x: 100, y: 100, width: 300, height: 400)
        let smallest = CGSize(width: 220, height: 180)
        func drag(_ side: Side, _ dx: CGFloat, _ dy: CGFloat) -> CGRect {
            RoomWindowResizeRules.frame(start, side: side, by: CGSize(width: dx, height: dy), smallest: smallest)
        }
        XCTAssertEqual(drag(.right, 40, 90), CGRect(x: 100, y: 100, width: 340, height: 400))
        XCTAssertEqual(drag(.left, -40, 90), CGRect(x: 60, y: 100, width: 340, height: 400))
        XCTAssertEqual(drag(.top, 90, 30), CGRect(x: 100, y: 100, width: 300, height: 430))
        XCTAssertEqual(drag(.bottom, 90, -30), CGRect(x: 100, y: 70, width: 300, height: 430))
        XCTAssertEqual(drag([.left, .bottom], -10, -20), CGRect(x: 90, y: 80, width: 310, height: 420))
    }

    func testItIsNeverUnderItsSmallest() {
        let start = CGRect(x: 100, y: 100, width: 300, height: 400)
        let made = RoomWindowResizeRules.frame(start, side: [.left, .bottom], by: CGSize(width: 900, height: 900),
                                               smallest: CGSize(width: 220, height: 180))
        XCTAssertEqual(made, CGRect(x: 180, y: 320, width: 220, height: 180))
        XCTAssertEqual(made.maxX, start.maxX)
        XCTAssertEqual(made.maxY, start.maxY)
    }
}
