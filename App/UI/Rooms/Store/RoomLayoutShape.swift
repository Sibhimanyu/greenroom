//
//  RoomLayoutShape.swift
//  Greenroom Rooms
//
//  A picture's own shape in the layout editor (plans/rooms/briefs/day-28-layout-shape.md): which shape each part's
//  picture arrives in, the magnet that holds a dragged corner to it, and the one press back to it. Shapes are width
//  over height as shown. Places are shares of the canvas, whose own shape says what a share is in points.
//  Pure: the tests compile this file as it is.
//

import CoreGraphics
import Foundation

/// The shapes of what is arriving now. Nil: not arriving and never seen.
struct RoomSourceShapes: Equatable {
    var camera: Double?
    var second: Double?
    var screen: Double?
    /// Who is talking, and the one after them.
    var talking: Double?
    var next: Double?
    /// The room's own pictures, by key.
    var pictures: [String: Double] = [:]
    /// This Mac's display: what a screen is taken for before one has arrived.
    var display: Double?

    static let usual = 16.0 / 9

    /// `fresh` over these: what has stopped arriving keeps its last shape.
    func keeping(_ fresh: RoomSourceShapes) -> RoomSourceShapes {
        var out = self
        out.camera = fresh.camera ?? camera
        out.second = fresh.second ?? second
        out.screen = fresh.screen ?? screen
        out.talking = fresh.talking ?? talking
        out.next = fresh.next ?? next
        out.pictures.merge(fresh.pictures) { _, new in new }
        out.display = fresh.display ?? display
        return out
    }

    /// The shape of this part's picture. Nil for what is not one picture (words, many people) or is not drawn to its
    /// box's shape (a circle, a cutout).
    func shape(of part: RoomLayoutPart) -> Double? {
        guard let role = part.known, part.drawnShape != .circle, part.drawnShape != .cutout else { return nil }
        let found: Double?
        switch role {
        case .me: found = camera ?? Self.usual
        case .second: found = second ?? Self.usual
        case .talking: found = talking ?? Self.usual
        case .next: found = next ?? Self.usual
        case .screen: found = screen ?? display
        case .picture: found = part.picture.flatMap { pictures[$0] }
        case .everyone, .list, .chat, .question, .code: found = nil
        }
        return found.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
}

enum RoomLayoutShape {
    /// How near the shape's line, in points of the canvas, a corner catches; and how far it goes before it lets go.
    static let catchPoints: CGFloat = 10
    static let letGoPoints: CGFloat = 16
    /// Within this share of the shape, a part is in it.
    static let same = 0.005

    static func ofBox(_ rect: UnitRect, canvasShape: CGFloat) -> Double { rect.w / rect.h * Double(canvasShape) }

    static func matches(_ rect: UnitRect, _ shape: Double, canvasShape: CGFloat) -> Bool {
        abs(ofBox(rect, canvasShape: canvasShape) / shape - 1) <= same
    }

    /// Which way the corner lies from the one that stays.
    private static func way(_ corner: RoomLayoutCorner) -> (x: Double, y: Double) {
        (corner == .topLeft || corner == .bottomLeft ? -1 : 1, corner == .topLeft || corner == .topRight ? -1 : 1)
    }

    /// The corner that stays, and the free corner of `free`, in points.
    private static func ends(_ corner: RoomLayoutCorner, _ start: UnitRect, _ free: UnitRect,
                             _ canvas: CGSize) -> (anchor: CGPoint, moved: CGPoint) {
        let s = way(corner)
        return (CGPoint(x: (s.x > 0 ? start.x : start.maxX) * canvas.width, y: (s.y > 0 ? start.y : start.maxY) * canvas.height),
                corner.point(of: RoomLayoutEditing.frame(free, in: canvas)))
    }

    /// How far, in points, the free corner is from the line of boxes of `shape` that keep the opposite corner.
    static func distance(_ corner: RoomLayoutCorner, start: UnitRect, free: UnitRect, shape: Double, in canvas: CGSize) -> CGFloat {
        let (anchor, moved) = ends(corner, start, free, canvas)
        let s = way(corner), length = (shape * shape + 1).squareRoot()
        let x = Double(moved.x - anchor.x), y = Double(moved.y - anchor.y)
        return CGFloat(abs(x * s.y - y * s.x * shape) / length)
    }

    /// The box of `shape` whose size follows the pointer (`free`, where the corner would be), the opposite corner
    /// staying. It grows or shrinks along the shape to a guide within `threshold` points (none under 0). Never off
    /// the canvas or under the smallest part; nil where no box of this shape can be both.
    static func shaped(_ corner: RoomLayoutCorner, start: UnitRect, free: UnitRect, shape: Double, in canvas: CGSize,
                       neighbours: [UnitRect], threshold: Double) -> ShotEditorRules.Snap? {
        let (anchor, moved) = ends(corner, start, free, canvas)
        let s = way(corner)
        let width = Double(canvas.width), height = Double(canvas.height)
        let ax = Double(anchor.x), ay = Double(anchor.y)
        // `tall` is the box's height in points; its width is `tall * shape`.
        let least = max(ShotBox.minimum * height, ShotBox.minimum * width / shape)
        let most = min(s.y > 0 ? height - ay : ay, (s.x > 0 ? width - ax : ax) / shape)
        guard least <= most + 1e-6 else { return nil }
        func within(_ t: Double) -> Double { max(min(t, most), least) }
        var tall = within((Double(moved.x - anchor.x) * s.x * shape + Double(moved.y - anchor.y) * s.y) / (shape * shape + 1))
        let linesX = ShotEditorRules.stickyLines(neighbours, horizontal: true)
        let linesY = ShotEditorRules.stickyLines(neighbours, horizontal: false)
        if threshold >= 0 {
            var best: (off: Double, tall: Double)?
            func offer(_ wanted: Double, off: Double) {
                guard off <= threshold, wanted >= least - 1e-6, wanted <= most + 1e-6, off < (best?.off ?? .infinity) else { return }
                best = (off, wanted)
            }
            for line in linesX {
                let at = line * width
                offer((at - ax) * s.x / shape, off: abs(at - (ax + s.x * shape * tall)))
            }
            for line in linesY {
                let at = line * height
                offer((at - ay) * s.y, off: abs(at - (ay + s.y * tall)))
            }
            if let best { tall = within(best.tall) }
        }
        let w = tall * shape / width, h = tall / height
        var out = ShotEditorRules.Snap(rect: UnitRect(x: s.x > 0 ? start.x : start.maxX - w,
                                                      y: s.y > 0 ? start.y : start.maxY - h, w: w, h: h))
        if threshold >= 0 {
            let x = ax + s.x * shape * tall, y = ay + s.y * tall
            out.guidesX = linesX.first { abs($0 * width - x) < 0.01 }.map { [$0] } ?? []
            out.guidesY = linesY.first { abs($0 * height - y) < 0.01 }.map { [$0] } ?? []
        }
        return out
    }

    /// `rect` in its picture's own shape: the same centre and, as near as fits on the canvas, the same area. Nil when
    /// it is in that shape already, or the shape cannot be a part at all.
    static func fitted(_ rect: UnitRect, to shape: Double, canvasShape: CGFloat) -> UnitRect? {
        guard shape > 0, canvasShape > 0, rect.w > 0, rect.h > 0, !matches(rect, shape, canvasShape: canvasShape) else { return nil }
        let ratio = shape / Double(canvasShape)
        var w = (rect.w * rect.h * ratio).squareRoot()
        var h = w / ratio
        let most = min(1 / w, 1 / h), least = max(ShotBox.minimum / w, ShotBox.minimum / h)
        guard least <= most else { return nil }
        let by = max(min(1, most), least)
        w *= by
        h *= by
        return UnitRect(x: max(min(rect.x + (rect.w - w) / 2, 1 - w), 0), y: max(min(rect.y + (rect.h - h) / 2, 1 - h), 0), w: w, h: h)
    }
}

extension RoomLayoutEditing {
    /// A drag holds the chosen part, and it is in its picture's own shape.
    func atOwnShape(_ own: Double?, canvasShape: CGFloat) -> Bool {
        guard dragging, let own, let part else { return false }
        return RoomLayoutShape.matches(part.rect, own, canvasShape: canvasShape)
    }

    /// "Original shape" would change the chosen part.
    func canTakeOwnShape(_ own: Double?, canvasShape: CGFloat) -> Bool {
        guard let own, let part else { return false }
        return RoomLayoutShape.fitted(part.rect, to: own, canvasShape: canvasShape) != nil
    }

    mutating func takeOwnShape(_ own: Double?, canvasShape: CGFloat) {
        guard let own, let part, let rect = RoomLayoutShape.fitted(part.rect, to: own, canvasShape: canvasShape) else { return }
        change { $0.rect = rect }
    }

    /// The second press of a double click: on a corner of the chosen part it is "Original shape".
    mutating func pressAgain(_ point: CGPoint, in canvas: CGSize, own: (RoomLayoutPart) -> Double?, canvasShape: CGFloat) {
        press(point, in: canvas)
        guard drag?.corner != nil, let part, let shape = own(part) else { return }
        release()
        takeOwnShape(shape, canvasShape: canvasShape)
    }
}
