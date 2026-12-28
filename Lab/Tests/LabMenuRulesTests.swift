//
//  LabMenuRulesTests.swift
//
//  The pure rules of Lab's one menu: where the card goes, the arrows and a typed letter, a shared reason said once.
//
import XCTest

final class LabMenuRulesTests: XCTestCase {
    private let window = CGSize(width: 1000, height: 700)
    private let size = CGSize(width: 240, height: 300)

    private func place(_ anchor: CGRect, size: CGSize? = nil, window: CGSize? = nil, above: Bool = false) -> CGRect {
        LabMenuRules.place(anchor: anchor, size: size ?? self.size, window: window ?? self.window, above: above)
    }

    func testUnderTheButtonWithLeftEdgesInLine() {
        XCTAssertEqual(place(CGRect(x: 100, y: 50, width: 40, height: 30)), CGRect(x: 100, y: 86, width: 240, height: 300))
    }

    func testFlipsToTheLeftAtTheRightEdge() {
        XCTAssertEqual(place(CGRect(x: 940, y: 50, width: 40, height: 30)).maxX, 980)
    }

    func testFlipsOverTheButtonAtTheBottom() {
        let at = place(CGRect(x: 100, y: 650, width: 40, height: 30))
        XCTAssertEqual(at.maxY, 644)
        XCTAssertEqual(at.height, 300)
    }

    func testAbovePrefersOverWhereThereIsRoom() {
        XCTAssertEqual(place(CGRect(x: 100, y: 400, width: 40, height: 30), above: true).maxY, 394)
        // No room over it: under.
        XCTAssertEqual(place(CGRect(x: 100, y: 20, width: 40, height: 30), above: true).minY, 56)
    }

    func testALongListIsCutToTheRoomAndStaysInside() {
        let at = place(CGRect(x: 100, y: 100, width: 40, height: 30), size: CGSize(width: 240, height: 2000))
        XCTAssertEqual(at.minY, 136)
        XCTAssertEqual(at.maxY, 692)
    }

    func testCoversTheButtonInAWindowTooShortForEitherSide() {
        let at = place(CGRect(x: 40, y: 100, width: 80, height: 30), window: CGSize(width: 430, height: 240))
        XCTAssertEqual(at.minY, 8)
        XCTAssertEqual(at.height, 224)
    }

    func testAtAPointerNearTheCorner() {
        let at = place(CGRect(x: 995, y: 695, width: 0, height: 0))
        XCTAssertGreaterThanOrEqual(at.minX, 8)
        XCTAssertLessThanOrEqual(at.maxX, 992)
        XCTAssertLessThanOrEqual(at.maxY, 692)
    }

    private var rows: [LabMenuRow] {
        [LabMenuRow("Open"), .note("A line"), LabMenuRow("Control", unavailable: "Away."), LabMenuRow("Rename"), LabMenuRow("Remove")]
    }

    func testArrowsSkipWhatCannotBePressedAndWrap() {
        XCTAssertEqual(LabMenuRules.step(rows, from: nil, by: 1), "Open")
        XCTAssertEqual(LabMenuRules.step(rows, from: nil, by: -1), "Remove")
        XCTAssertEqual(LabMenuRules.step(rows, from: "Open", by: 1), "Rename")
        XCTAssertEqual(LabMenuRules.step(rows, from: "Remove", by: 1), "Open")
        XCTAssertEqual(LabMenuRules.step(rows, from: "Open", by: -1), "Remove")
        XCTAssertNil(LabMenuRules.step([.note("x")], from: nil, by: 1))
    }

    func testFirstLetterGoesRound() {
        XCTAssertEqual(LabMenuRules.find(rows, from: nil, letter: "r"), "Rename")
        XCTAssertEqual(LabMenuRules.find(rows, from: "Rename", letter: "R"), "Remove")
        XCTAssertEqual(LabMenuRules.find(rows, from: "Remove", letter: "r"), "Rename")
        XCTAssertNil(LabMenuRules.find(rows, from: nil, letter: "c"), "Control cannot be pressed")
    }

    func testGroupsDrawALineBetweenAndDropEmptyOnes() {
        let out = LabMenuRules.groups([(heading: "A", rows: [LabMenuRow("1")]), (heading: "B", rows: []), (heading: "C", rows: [LabMenuRow("2")])])
        XCTAssertEqual(out.map(\.startsGroup), [false, true])
        XCTAssertEqual(out.map(\.heading), ["A", "C"])
    }

    func testASharedReasonIsSaidOncePerGroup() {
        let out = LabMenuRules.reasonOnce(LabMenuRules.groups([
            [LabMenuRow("Lock"), LabMenuRow("Sleep", unavailable: "No."), LabMenuRow("Restart", unavailable: "No.")],
            [LabMenuRow("Wake", unavailable: "Awake.")],
        ]))
        XCTAssertEqual(out.map(\.title), ["Lock", "Sleep", "Restart", "No.", "Wake"])
        XCTAssertEqual(out.compactMap(\.unavailable), ["Awake."])
        XCTAssertFalse(out[1].pressable)
        XCTAssertTrue(out[3].note)
    }

    func testDifferentReasonsStayUnderTheirRows() {
        let out = LabMenuRules.reasonOnce([LabMenuRow("A", unavailable: "One."), LabMenuRow("B", unavailable: "Two.")])
        XCTAssertEqual(out.compactMap(\.unavailable), ["One.", "Two."])
        XCTAssertEqual(out.count, 2)
    }

    func testAListWaitingForOneThingSaysItOnce() {
        let out = LabMenuRules.reasonOnce(LabMenuRules.groups([
            [LabMenuRow("A", unavailable: "No."), LabMenuRow("B", unavailable: "No.")], [LabMenuRow("C", unavailable: "No.")],
        ]))
        XCTAssertEqual(out.filter(\.note).map(\.title), ["No."])
        XCTAssertTrue(out.compactMap(\.unavailable).isEmpty)
    }

    func testOnlyWhatWorks() {
        var kept = LabMenuRow("Wake", unavailable: "No address.")
        kept.always = true
        let out = LabMenuRules.working(LabMenuRules.groups([
            [LabMenuRow("Open"), LabMenuRow("Control", unavailable: "Away.")],
            [.page("Power") { [LabMenuRow("Lock", unavailable: "Away."), .note("n")] }, kept],
            [.page("Identity") { [LabMenuRow("Identify", unavailable: "Away."), LabMenuRow("Rename")] }],
        ]))
        XCTAssertEqual(out.map(\.title), ["Open", "Wake", "Identity"])
        XCTAssertEqual(out.map(\.startsGroup), [false, true, true])
        XCTAssertEqual(out[2].page?().map(\.title), ["Rename"])
    }
}
