import XCTest

final class PanelTextSizeRulesTests: XCTestCase {
    private typealias R = PanelTextSizeRules

    // Spec: side-panels R12
    func testStepsGoUpAndDownAndStopAtTheEnds() {
        XCTAssertEqual(R.apply(.bigger, to: 1), 1.15)
        XCTAssertEqual(R.apply(.smaller, to: 1), 0.9)
        XCTAssertEqual(R.apply(.bigger, to: 2), 2)
        XCTAssertEqual(R.apply(.smaller, to: 0.8), 0.8)
        XCTAssertEqual(R.apply(.reset, to: 1.75), 1)
        XCTAssertEqual(R.apply(.smaller, to: R.apply(.bigger, to: 1.3)), 1.3)
    }

    // Spec: side-panels R12
    func testASavedSizeIsKeptInRange() {
        XCTAssertEqual(R.restored(0), 1, "nothing saved")
        XCTAssertEqual(R.restored(.nan), 1)
        XCTAssertEqual(R.restored(1.5), 1.5)
        XCTAssertEqual(R.restored(9), 2)
        XCTAssertEqual(R.restored(0.1), 0.8)
    }

    // Spec: side-panels R12
    func testOnlyCommandWithPlusMinusOrZeroCounts() {
        XCTAssertEqual(R.change(characters: "=", command: true, control: false, option: false), .bigger)
        XCTAssertEqual(R.change(characters: "+", command: true, control: false, option: false), .bigger)
        XCTAssertEqual(R.change(characters: "-", command: true, control: false, option: false), .smaller)
        XCTAssertEqual(R.change(characters: "0", command: true, control: false, option: false), .reset)
        XCTAssertNil(R.change(characters: "-", command: false, control: false, option: false), "typing a dash")
        XCTAssertNil(R.change(characters: "=", command: true, control: true, option: false))
        XCTAssertNil(R.change(characters: "0", command: true, control: false, option: true))
        XCTAssertNil(R.change(characters: "a", command: true, control: false, option: false))
    }
}
