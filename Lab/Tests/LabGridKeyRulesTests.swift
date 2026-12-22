import XCTest

final class LabGridKeyRulesTests: XCTestCase {
    // a b c / d e
    private let shown = ["a", "b", "c", "d", "e"]
    private lazy var frames: [String: CGRect] = Dictionary(uniqueKeysWithValues: shown.enumerated().map {
        ($0.element, CGRect(x: CGFloat($0.offset % 3) * 110, y: CGFloat($0.offset / 3) * 110, width: 100, height: 100))
    })

    private func next(_ from: String?, _ d: LabGridKeyRules.Direction) -> String? {
        LabGridKeyRules.next(from: from, d, shown: shown, frames: frames)
    }

    func testNothingSelectedTakesTheFirst() {
        XCTAssertEqual(next(nil, .down), "a")
        XCTAssertNil(LabGridKeyRules.next(from: nil, .left, shown: [], frames: [:]))
    }

    func testLeftAndRightWalkTheOrderAndStopAtTheEnds() {
        XCTAssertEqual(next("c", .right), "d")
        XCTAssertEqual(next("a", .left), "a")
        XCTAssertEqual(next("e", .right), "e")
    }

    func testUpAndDownTakeTheNearestCardInTheNextRow() {
        XCTAssertEqual(next("b", .down), "e")
        XCTAssertEqual(next("c", .down), "e")
        XCTAssertEqual(next("d", .up), "a")
        XCTAssertEqual(next("a", .up), "a")
        XCTAssertEqual(next("e", .down), "e")
    }
}
