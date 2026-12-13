import XCTest
import CoreGraphics

/// Moving a piece from one display of a two-display workspace to the other. Which display the meeting sees is
/// not a workspace matter (layouts-builder R50.2): the "Everyone sees" display choice is gone.
final class LayoutDisplayCrossingTests: XCTestCase {
    private let cell = LayoutGeometry.cell
    private let laptop = CGSize(width: 1440, height: 900)
    private let projector = CGSize(width: 2880, height: 1800)
    private let meeting = LayoutPiece.Kind.meeting(fillsDisplay: false, startsHidden: false)
    private let fillingMeeting = LayoutPiece.Kind.meeting(fillsDisplay: true, startsHidden: false)

    private func app(_ id: String, at rect: UnitRect) -> LayoutPiece {
        LayoutPiece(kind: .app(AppPiece(bundleID: id)), rect: rect)
    }

    private func template(main: [LayoutPiece] = [], second: [LayoutPiece] = []) -> LayoutTemplate {
        LayoutTemplate(name: "T", oneDisplay: main, twoDisplays: TwoDisplay(second: second))
    }

    private func move(_ t: LayoutTemplate, _ id: UUID, from: LayoutSlot, to: LayoutSlot,
                      at p: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> Result<LayoutTemplate, LayoutPieceMoveRefusal> {
        t.movingPiece(id, from: from, to: to, at: p, fromDisplay: laptop, toDisplay: projector, snapThreshold: 0)
    }

    // MARK: Moving

    func testMoveKeepsIdAndSettingsAndChangesSide() throws {
        let p = app("com.apple.Safari", at: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))
        let t = template(main: [p])
        let out = try move(t, p.id, from: .main, to: .second).get()
        XCTAssertTrue(out.oneDisplay.isEmpty)
        let landed = try XCTUnwrap(out.twoDisplays?.second.first)
        XCTAssertEqual(landed.id, p.id)
        XCTAssertEqual(landed.kind, p.kind)
    }

    func testLandsWhereDroppedOnTheGrid() throws {
        let p = app("a", at: UnitRect(x: 0, y: 0, w: 0.25, h: 0.25))
        let out = try move(template(main: [p]), p.id, from: .main, to: .second, at: CGPoint(x: 0.6, y: 0.6)).get()
        let r = try XCTUnwrap(out.twoDisplays?.second.first?.rect)
        XCTAssertEqual(r.x / cell, (r.x / cell).rounded(), accuracy: 1e-6)
        XCTAssertEqual(r.y / cell, (r.y / cell).rounded(), accuracy: 1e-6)
        // The pointer is inside the piece (it is carried by its middle).
        XCTAssertTrue(r.x <= 0.6 && r.maxX >= 0.6 - cell)
    }

    func testClampedInsideTheTargetDisplay() throws {
        let p = app("a", at: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))
        let out = try move(template(main: [p]), p.id, from: .main, to: .second, at: CGPoint(x: 1.2, y: 1.4)).get()
        let r = try XCTUnwrap(out.twoDisplays?.second.first?.rect)
        XCTAssertLessThanOrEqual(r.maxX, 1 + 1e-9)
        XCTAssertLessThanOrEqual(r.maxY, 1 + 1e-9)
        XCTAssertGreaterThanOrEqual(r.x, 0)
    }

    func testKeepsItsSizeInPointsWhereItFits() throws {
        // 0.5 of 1440 = 720 pt. The projector's cell is 240 pt: three cells.
        let p = app("a", at: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))
        let out = try move(template(main: [p]), p.id, from: .main, to: .second, at: CGPoint(x: 0.5, y: 0.5)).get()
        let r = try XCTUnwrap(out.twoDisplays?.second.first?.rect)
        XCTAssertEqual(r.w, 3 * cell, accuracy: 1e-6)
        XCTAssertEqual(r.h, 3 * cell, accuracy: 1e-6)
    }

    func testNeverBelowItsMinimumOnTheTarget() throws {
        // A Chat is 280 x 200 pt at least: on the big display that is two cells wide.
        let p = LayoutPiece(kind: .chat, rect: UnitRect(x: 0, y: 0, w: cell, h: cell))
        let out = try move(template(main: [p]), p.id, from: .main, to: .second).get()
        let r = try XCTUnwrap(out.twoDisplays?.second.first?.rect)
        let min = LayoutGeometry.minimumUnitSize(for: .chat, display: projector)
        XCTAssertGreaterThanOrEqual(r.w, min.w - 1e-6)
        XCTAssertGreaterThanOrEqual(r.h, min.h - 1e-6)
    }

    func testOverlapGoesToFreeSpace() throws {
        let p = app("a", at: UnitRect(x: 0, y: 0, w: 0.25, h: 0.25))
        let blocker = app("b", at: UnitRect(x: 0, y: 0, w: 0.5, h: 1))
        let out = try move(template(main: [p], second: [blocker]), p.id, from: .main, to: .second,
                           at: CGPoint(x: 0.55, y: 0.25)).get()
        let landed = try XCTUnwrap(out.twoDisplays?.second.first { $0.id == p.id }?.rect)
        XCTAssertFalse(LayoutGeometry.overlaps(landed, blocker.rect))
    }

    func testNoRoomRefusesAndChangesNothing() {
        let p = app("a", at: UnitRect(x: 0, y: 0, w: 0.25, h: 0.25))
        let full = LayoutPiece(kind: fillingMeeting, rect: .full)
        let t = template(main: [p], second: [full])
        guard case let .failure(why) = move(t, p.id, from: .main, to: .second) else { return XCTFail("moved") }
        XCTAssertEqual(why, .noRoom)
        XCTAssertFalse(why.message.isEmpty)
    }

    func testRoomScreenOnlyGoesToTheSecondDisplay() {
        let room = LayoutPiece(kind: .roomScreen, rect: .full)
        let t = template(main: [], second: [room])
        guard case let .failure(why) = move(t, room.id, from: .second, to: .main) else { return XCTFail("moved") }
        XCTAssertEqual(why, .roomScreenOnSecondOnly)
    }

    func testFillingMeetingStopsFillingOnMain() throws {
        let m = LayoutPiece(kind: fillingMeeting, rect: .full)
        let out = try move(template(main: [], second: [m]), m.id, from: .second, to: .main).get()
        let landed = try XCTUnwrap(out.oneDisplay.first)
        XCTAssertEqual(landed.kind, meeting)
        XCTAssertLessThan(landed.rect.w, 1)
        XCTAssertLessThan(landed.rect.h, 1)
    }

    func testSameDisplayAndMissingPieceAndOneDisplay() {
        let p = app("a", at: UnitRect(x: 0, y: 0, w: 0.25, h: 0.25))
        let t = template(main: [p])
        XCTAssertEqual(move(t, p.id, from: .main, to: .main).failureValue, .sameDisplay)
        XCTAssertEqual(move(t, UUID(), from: .main, to: .second).failureValue, .notFound)
        let one = LayoutTemplate(name: "One", oneDisplay: [p])
        XCTAssertEqual(move(one, p.id, from: .main, to: .second).failureValue, .needsTwoDisplays)
    }

    func testMovingLeavesTheOtherPiecesAlone() throws {
        let a = app("a", at: UnitRect(x: 0, y: 0, w: 0.25, h: 0.25))
        let b = app("b", at: UnitRect(x: 0.5, y: 0.5, w: 0.25, h: 0.25))
        let out = try move(template(main: [a, b]), a.id, from: .main, to: .second).get()
        XCTAssertEqual(out.oneDisplay, [b])
    }
}

private extension Result {
    var failureValue: Failure? { if case let .failure(e) = self { return e } else { return nil } }
}
