//
//  PreviewArrangerRules.swift
//  Greenroom
//
//  The pure hit testing of the arranger drawn over the live preview (docs/specs/studio-recording.md, R61.5): which
//  box, and which of its eight handles, is under a point, given the boxes' unit rects and the view's size. The
//  snapping itself is `ShotEditorRules`. Foundation and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

/// What the pointer is on: the inside of a box (a drag moves it) or one of its handles (a drag resizes it).
enum ArrangerHit: Equatable {
    case move(String)
    case resize(String, ShotHandle)

    var id: String {
        switch self {
        case .move(let id), .resize(let id, _): return id
        }
    }
}

enum PreviewArrangerRules {
    /// The width of a handle's grab zone, in points: half of it reaches outside the box. Corners are squares of
    /// this size, edges are bands of this width along the whole side between the corners.
    static let handleZone: CGFloat = 18

    /// A small box shrinks its zone so a third of each side is still the middle, which moves the box.
    static func zone(for frame: CGRect) -> CGFloat {
        min(handleZone, max(4, min(frame.width, frame.height) / 3))
    }

    static func frame(of rect: UnitRect, in size: CGSize) -> CGRect {
        CGRect(x: rect.x * size.width, y: rect.y * size.height, width: rect.w * size.width, height: rect.h * size.height)
    }

    /// Where a handle's knob is drawn: the corner, or the middle of the side.
    static func point(of handle: ShotHandle, in frame: CGRect) -> CGPoint {
        CGPoint(x: handle.movesLeft ? frame.minX : (handle.movesRight ? frame.maxX : frame.midX),
                y: handle.movesTop ? frame.minY : (handle.movesBottom ? frame.maxY : frame.midY))
    }

    /// 8 points as a fraction of the long side, like the scene editor's canvas.
    static func threshold(for size: CGSize) -> Double { 8 / Double(max(size.width, size.height, 1)) }

    /// The handle whose zone holds `p`, nil for the middle (or anywhere outside the zones).
    static func handle(at p: CGPoint, in frame: CGRect, zone: CGFloat) -> ShotHandle? {
        let r = zone / 2
        guard frame.insetBy(dx: -r, dy: -r).contains(p) else { return nil }
        let col = p.x <= frame.minX + r ? -1 : (p.x >= frame.maxX - r ? 1 : 0)
        let row = p.y <= frame.minY + r ? -1 : (p.y >= frame.maxY - r ? 1 : 0)
        switch (col, row) {
        case (-1, -1): return .topLeft
        case (1, -1): return .topRight
        case (1, 1): return .bottomRight
        case (-1, 1): return .bottomLeft
        case (0, -1): return .top
        case (0, 1): return .bottom
        case (-1, 0): return .left
        case (1, 0): return .right
        default: return nil
        }
    }

    /// The topmost box (`items` run back to front) with the pointer on its body or a handle.
    static func hit(at p: CGPoint, items: [(id: String, rect: UnitRect)], size: CGSize) -> ArrangerHit? {
        for item in items.reversed() {
            let f = frame(of: item.rect, in: size)
            if let h = handle(at: p, in: f, zone: zone(for: f)) { return .resize(item.id, h) }
            if f.contains(p) { return .move(item.id) }
        }
        return nil
    }

    /// The only places the overlay takes the pointer: each box grown by half a handle zone. Everywhere else the
    /// preview underneath keeps its clicks.
    static func hitRegions(items: [(id: String, rect: UnitRect)], size: CGSize) -> [CGRect] {
        items.map { item in
            let f = frame(of: item.rect, in: size)
            return f.insetBy(dx: -zone(for: f) / 2, dy: -zone(for: f) / 2)
        }
    }
}
