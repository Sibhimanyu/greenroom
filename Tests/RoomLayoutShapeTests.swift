import CoreGraphics
import XCTest

/// A picture's own shape in the layout editor: the magnet catching and letting go at each corner, Shift and Option,
/// the guides along the shape, the canvas's edge and the smallest part, and the one press back.
final class RoomLayoutShapeTests: XCTestCase {
    private let canvas = CGSize(width: 800, height: 450)
    private let wide = 16.0 / 9

    private func editing(_ rect: UnitRect, role: RoomLayoutRole = .me) -> RoomLayoutEditing {
        var made = RoomLayoutEditing(RoomOwnLayout(name: "My talk", parts: [RoomLayoutPart(id: "a", role: role, rect: rect)]))
        made.choose("a")
        return made
    }

    /// A 320 by 225 box: not 16:9, whose height would be 180.
    private let loose = UnitRect(x: 0.2, y: 0.2, w: 0.4, h: 0.5)

    private func grab(_ e: inout RoomLayoutEditing, _ corner: RoomLayoutCorner) {
        e.press(corner.point(of: RoomLayoutEditing.frame(e.part!.rect, in: canvas)), in: canvas)
        XCTAssertEqual(e.drag?.corner, corner)
    }

    private func aspect(_ e: RoomLayoutEditing) -> Double { RoomLayoutShape.ofBox(e.part!.rect, canvasShape: wide) }

    func testItCatchesNearTheShapeAndLetsGoFurtherOut() {
        var e = editing(loose)
        grab(&e, .bottomRight)
        // The corner 16 points under the shape\u{2019}s line (45 up from 225 leaves 180 for 320 wide): free.
        e.drag(by: CGSize(width: 0, height: -25), in: canvas, snap: false, own: wide)
        XCTAssertEqual(e.part!.rect.h * 450, 200, accuracy: 1e-6)
        XCTAssertEqual(e.catches, 0)
        e.release()
        e = editing(loose)
        grab(&e, .bottomRight)
        // 8 points of height off the shape is 7 from its line: caught, exactly, the top left staying.
        e.drag(by: CGSize(width: 0, height: -37), in: canvas, snap: true, own: wide)
        XCTAssertEqual(aspect(e), wide, accuracy: 1e-9)
        XCTAssertEqual(e.part!.rect.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(e.part!.rect.y, 0.2, accuracy: 1e-9)
        XCTAssertEqual(e.catches, 1)
        XCTAssertTrue(e.atOwnShape(wide, canvasShape: wide))
        // 14 from the line: still held. 20: let go.
        e.drag(by: CGSize(width: 0, height: -29), in: canvas, snap: true, own: wide)
        XCTAssertEqual(aspect(e), wide, accuracy: 1e-9)
        e.drag(by: CGSize(width: 0, height: -22), in: canvas, snap: true, own: wide)
        XCTAssertNotEqual(aspect(e), wide, accuracy: 0.01)
        XCTAssertFalse(e.atOwnShape(wide, canvasShape: wide))
        // Back at 14 it does not catch again.
        e.drag(by: CGSize(width: 0, height: -29), in: canvas, snap: true, own: wide)
        XCTAssertNotEqual(aspect(e), wide, accuracy: 0.01)
        XCTAssertEqual(e.catches, 1)
        XCTAssertEqual(e.turns, 2)
        e.release()
        XCTAssertFalse(e.atOwnShape(wide, canvasShape: wide))
        e.undo()
        XCTAssertFalse(e.changed)
    }

    func testEveryCornerKeepsTheOppositeOne() {
        // To a height of 180 for the width of 320, from each corner.
        for (corner, up) in [(RoomLayoutCorner.topLeft, 43.0), (.topRight, 43), (.bottomLeft, -43), (.bottomRight, -43)] {
            var e = editing(loose)
            let before = RoomLayoutEditing.frame(loose, in: canvas)
            grab(&e, corner)
            e.drag(by: CGSize(width: 0, height: up), in: canvas, snap: true, own: wide)
            XCTAssertEqual(aspect(e), wide, accuracy: 1e-9, "\(corner)")
            let after = RoomLayoutEditing.frame(e.part!.rect, in: canvas)
            let left = corner == .topLeft || corner == .bottomLeft, top = corner == .topLeft || corner == .topRight
            XCTAssertEqual(left ? after.maxX : after.minX, left ? before.maxX : before.minX, accuracy: 1e-6, "\(corner)")
            XCTAssertEqual(top ? after.maxY : after.minY, top ? before.maxY : before.minY, accuracy: 1e-6, "\(corner)")
        }
    }

    func testShiftKeepsTheShapeItHadAndOptionIsFree() {
        var e = editing(loose)
        grab(&e, .bottomRight)
        e.drag(by: CGSize(width: 100, height: 0), in: canvas, snap: true, own: wide, keep: true)
        XCTAssertEqual(aspect(e), 320.0 / 225, accuracy: 1e-9)
        XCTAssertGreaterThan(e.part!.rect.w, 0.4)
        XCTAssertEqual(e.catches, 0)
        // Option, though it is within a point of the shape.
        e.drag(by: CGSize(width: 0, height: -44), in: canvas, snap: false, own: wide)
        XCTAssertEqual(e.part!.rect.h * 450, 181, accuracy: 1e-6)
        XCTAssertEqual(e.guidesX, [])
        // Both: the shape it had, and no guides.
        e.drag(by: CGSize(width: 80, height: 0), in: canvas, snap: false, own: wide, keep: true)
        XCTAssertEqual(aspect(e), 320.0 / 225, accuracy: 1e-9)
        XCTAssertEqual(e.guidesX + e.guidesY, [])
    }

    func testAGuideMovesItAlongTheShape() {
        // 16:9 already: held from the start, with no tap. Its right edge 4 points short of the canvas\u{2019}s.
        var e = editing(UnitRect(x: 0.5, y: 0.1, w: 0.3, h: 0.3))
        grab(&e, .bottomRight)
        e.drag(by: CGSize(width: 156, height: 88), in: canvas, snap: true, own: wide)
        XCTAssertEqual(e.part!.rect.maxX, 1, accuracy: 1e-9)
        XCTAssertEqual(aspect(e), wide, accuracy: 1e-9)
        XCTAssertEqual(e.guidesX, [1])
        XCTAssertEqual(e.catches, 0)
    }

    func testTheShapeStaysAtTheCanvasEdgeAndTheSmallestSize() {
        // A square picture, at the foot of the canvas: it can be no taller than what is left.
        var e = editing(UnitRect(x: 0.2, y: 0.6, w: 0.2, h: 0.355))
        grab(&e, .bottomRight)
        e.drag(by: CGSize(width: 12, height: 300), in: canvas, snap: true, own: 1)
        XCTAssertEqual(e.part!.rect.maxY, 1, accuracy: 1e-9)
        XCTAssertEqual(aspect(e), 1, accuracy: 1e-9)
        e.release()
        grab(&e, .bottomRight)
        e.drag(by: CGSize(width: -600, height: -600), in: canvas, snap: true, own: 1, keep: true)
        XCTAssertEqual(min(e.part!.rect.w, e.part!.rect.h), ShotBox.minimum, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(max(e.part!.rect.w, e.part!.rect.h), ShotBox.minimum)
        XCTAssertEqual(aspect(e), 1, accuracy: 1e-9)
    }

    func testAPortraitPhoneAndAWideScreen() {
        for shape in [9.0 / 16, 21.0 / 9] {
            var e = editing(UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.4))
            grab(&e, .bottomRight)
            // Its own width for the height the box has, 5 points off.
            let target = 180 * shape
            e.drag(by: CGSize(width: target + 5 - 240, height: 0), in: canvas, snap: true, own: shape)
            XCTAssertEqual(aspect(e), shape, accuracy: 1e-9)
            XCTAssertEqual(e.catches, 1)
        }
    }

    func testWithNoKnownShapeACornerIsFree() {
        var e = editing(loose)
        grab(&e, .bottomRight)
        e.drag(by: CGSize(width: 0, height: -44), in: canvas, snap: false, own: nil)
        XCTAssertEqual(e.part!.rect.h * 450, 181, accuracy: 1e-6)
        XCTAssertFalse(e.atOwnShape(nil, canvasShape: wide))
        XCTAssertFalse(e.canTakeOwnShape(nil, canvasShape: wide))
    }

    func testTheButtonKeepsTheCentreAndTheAreaAndUndoIsOneStep() {
        var e = editing(loose)
        XCTAssertTrue(e.canTakeOwnShape(wide, canvasShape: wide))
        e.takeOwnShape(wide, canvasShape: wide)
        let r = e.part!.rect
        XCTAssertEqual(aspect(e), wide, accuracy: 1e-9)
        XCTAssertEqual(r.w * r.h, 0.2, accuracy: 1e-9)
        XCTAssertEqual(r.x + r.w / 2, 0.4, accuracy: 1e-9)
        XCTAssertEqual(r.y + r.h / 2, 0.45, accuracy: 1e-9)
        XCTAssertFalse(e.canTakeOwnShape(wide, canvasShape: wide))
        e.undo()
        XCTAssertFalse(e.changed)
        XCTAssertFalse(e.canUndo)
    }

    func testTheButtonStaysInsideTheCanvas() {
        for shape in [9.0 / 16, 1, 4, wide] {
            for rect in [UnitRect(x: 0, y: 0, w: 1, h: 0.3), UnitRect(x: 0.9, y: 0, w: 0.1, h: 1)] {
                guard let made = RoomLayoutShape.fitted(rect, to: shape, canvasShape: wide) else { continue }
                XCTAssertEqual(RoomLayoutShape.ofBox(made, canvasShape: wide), shape, accuracy: 1e-9)
                XCTAssertTrue(made.x >= -1e-9 && made.y >= -1e-9 && made.maxX <= 1 + 1e-9 && made.maxY <= 1 + 1e-9)
                XCTAssertGreaterThanOrEqual(min(made.w, made.h), ShotBox.minimum - 1e-9)
            }
        }
    }

    func testADoubleClickOnACornerIsTheButton() {
        var e = editing(loose)
        let corner = CGPoint(x: 0.6 * 800, y: 0.7 * 450)
        e.pressAgain(corner, in: canvas, own: { _ in self.wide }, canvasShape: wide)
        XCTAssertEqual(aspect(e), wide, accuracy: 1e-9)
        XCTAssertNil(e.drag)
        e.undo()
        XCTAssertFalse(e.changed)
        // On the body of the part it is a plain press.
        e.pressAgain(CGPoint(x: 0.4 * 800, y: 0.4 * 450), in: canvas, own: { _ in self.wide }, canvasShape: wide)
        XCTAssertFalse(e.changed)
        XCTAssertNotNil(e.drag)
    }

    func testWhichPartsHaveAShape() {
        var shapes = RoomSourceShapes(camera: 9.0 / 16, display: 1.6)
        shapes.pictures = ["p": 2]
        func shape(_ role: RoomLayoutRole, _ look: LayerShape = .rounded, picture: String? = nil) -> Double? {
            shapes.shape(of: RoomLayoutPart(role: role, rect: loose, shape: look, picture: picture))
        }
        XCTAssertEqual(shape(.me), 9.0 / 16)
        XCTAssertEqual(shape(.second), wide)
        XCTAssertEqual(shape(.talking), wide)
        XCTAssertEqual(shape(.screen), 1.6)
        XCTAssertEqual(shape(.picture, picture: "p"), 2)
        XCTAssertNil(shape(.picture, picture: "gone"))
        for role in [RoomLayoutRole.everyone, .chat, .question, .code] { XCTAssertNil(shape(role)) }
        XCTAssertNil(shape(.me, .circle))
        XCTAssertNil(shape(.me, .cutout))
        // What stops arriving keeps its last shape; a new one replaces it and no layout moves.
        let later = shapes.keeping(RoomSourceShapes(screen: 21.0 / 9))
        XCTAssertEqual(later.camera, 9.0 / 16)
        XCTAssertEqual(later.screen, 21.0 / 9)
        XCTAssertEqual(later.keeping(RoomSourceShapes()).screen, 21.0 / 9)
    }

    @MainActor func testTheEditorReadsWhatArrivesAndLeavesTheLayoutAlone() {
        let layout = RoomOwnLayout(name: "My talk", parts: [RoomLayoutPart(id: "a", role: .me, rect: loose)])
        let model = RoomLayoutEditorModel(.make(.edit(layout), room: UUID(), own: [layout], screen: true, others: 1, place: .recording,
                                                secondCamera: false, pictures: []))
        model.editing.choose("a")
        XCTAssertEqual(model.ownShape, wide)
        model.arriving = { RoomSourceShapes(camera: 0.75) }
        model.refresh()
        XCTAssertEqual(model.ownShape, 0.75)
        XCTAssertFalse(model.editing.changed)
    }
}
