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

    func testPastTheLaidOutRowsUpAndDownStepByARow() {
        let top = frames.filter { ["a", "b", "c"].contains($0.key) }
        func go(_ from: String, _ d: LabGridKeyRules.Direction) -> String? { LabGridKeyRules.next(from: from, d, shown: shown, frames: top) }
        XCTAssertEqual(go("b", .down), "e")
        XCTAssertEqual(go("c", .down), "e", "a short last row")
        XCTAssertEqual(go("e", .up), "b", "no frame of its own")
        XCTAssertEqual(go("e", .down), "e")
        XCTAssertEqual(go("b", .up), "b")
    }
}
