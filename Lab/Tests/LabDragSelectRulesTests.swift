import XCTest

final class LabDragSelectRulesTests: XCTestCase {
    private let frames = [
        "a": CGRect(x: 20, y: 20, width: 100, height: 80),
        "b": CGRect(x: 136, y: 20, width: 100, height: 80),
        "c": CGRect(x: 20, y: 116, width: 100, height: 80),
    ]
    private let shown = ["a", "b", "c"]

    private func hits(_ from: CGPoint, _ to: CGPoint, shown: [String]? = nil) -> Set<String> {
        LabDragSelectRules.hits(LabDragSelectRules.box(from: from, to: to), frames: frames, shown: shown ?? self.shown)
    }

    func testBoxIsTheSameWhicheverWayTheDragWent() {
        let want = CGRect(x: 10, y: 20, width: 30, height: 40)
        XCTAssertEqual(LabDragSelectRules.box(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 40, y: 60)), want)
        XCTAssertEqual(LabDragSelectRules.box(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 10, y: 20)), want)
        XCTAssertEqual(LabDragSelectRules.box(from: CGPoint(x: 40, y: 20), to: CGPoint(x: 10, y: 60)), want)
    }

    func testAnyOverlapPicksTheCard() {
        XCTAssertEqual(hits(.zero, CGPoint(x: 21, y: 21)), ["a"])
        XCTAssertEqual(hits(CGPoint(x: 0, y: 0), CGPoint(x: 140, y: 30)), ["a", "b"])
        XCTAssertEqual(hits(CGPoint(x: 300, y: 300), CGPoint(x: 0, y: 0)), ["a", "b", "c"])
    }

    func testAStraightDragPicksTheCardsItCrosses() {
        XCTAssertEqual(hits(CGPoint(x: 0, y: 60), CGPoint(x: 200, y: 60)), ["a", "b"])
        XCTAssertEqual(hits(CGPoint(x: 70, y: 0), CGPoint(x: 70, y: 150)), ["a", "c"])
    }

    func testTheGapAndATouchedEdgePickNothing() {
        XCTAssertEqual(hits(CGPoint(x: 124, y: 0), CGPoint(x: 132, y: 300)), [])
        XCTAssertEqual(hits(CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 300)), [])
    }

    func testHiddenAndUnmeasuredCardsAreNotPicked() {
        XCTAssertEqual(hits(.zero, CGPoint(x: 300, y: 300), shown: ["b", "d"]), ["b"])
    }

    func testADragStartsOnlyOffTheCards() {
        XCTAssertTrue(LabDragSelectRules.canStart(at: CGPoint(x: 128, y: 50), frames: frames, shown: shown))
        XCTAssertFalse(LabDragSelectRules.canStart(at: CGPoint(x: 50, y: 50), frames: frames, shown: shown))
        // A frame left behind by a card the search now hides does not block.
        XCTAssertTrue(LabDragSelectRules.canStart(at: CGPoint(x: 50, y: 50), frames: frames, shown: ["b"]))
    }

    func testModeFromModifiers() {
        XCTAssertEqual(LabDragSelectRules.mode(shift: false, command: false), .replace)
        XCTAssertEqual(LabDragSelectRules.mode(shift: true, command: false), .extend)
        XCTAssertEqual(LabDragSelectRules.mode(shift: false, command: true), .toggle)
        XCTAssertEqual(LabDragSelectRules.mode(shift: true, command: true), .toggle)
    }

    func testPlainReplacesShiftExtendsCommandToggles() {
        XCTAssertEqual(LabDragSelectRules.selection(base: ["a"], hits: ["b"], mode: .replace), ["b"])
        XCTAssertEqual(LabDragSelectRules.selection(base: ["a"], hits: [], mode: .replace), [])
        XCTAssertEqual(LabDragSelectRules.selection(base: ["a"], hits: ["a", "b"], mode: .extend), ["a", "b"])
        XCTAssertEqual(LabDragSelectRules.selection(base: ["a"], hits: [], mode: .extend), ["a"])
        XCTAssertEqual(LabDragSelectRules.selection(base: ["a", "c"], hits: ["a", "b"], mode: .toggle), ["b", "c"])
    }
}
