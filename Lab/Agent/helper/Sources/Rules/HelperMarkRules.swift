//
//  HelperMarkRules.swift
//
//  Marks from the control room, as the overlay draws them. Marks arrive in 0..1 device coordinates
//  (top-left origin, relative to the captured display). This file keeps the board of strokes (begin, more
//  points, erase one, clear) and turns it into Greenroom's own `ScreenAnnotationModel.Mark`s, so the overlay
//  paints with the existing `AnnotationPainter` and a circle, arrow or pen stroke looks exactly like it does in
//  Greenroom (App/Recording/ScreenAnnotation.swift, compiled in place).
//
//  The unit-to-points arithmetic is `MarkProjection.canvasPoint` (same file) for an interior point; it is written
//  out here because MarkProjection refuses points on the far edge (`contains`), and a mark may touch 1.0.
//
import AppKit
import Foundation

struct OverlayMark: Equatable {
    var id: String
    var tool: HostTool
    /// `#RRGGBB`.
    var colorHex: String
    var points: [UnitPoint]
}

/// Every stroke on the tester's screen, in the order it was begun.
struct MarkBoard: Equatable {
    /// More points than this on one stroke are ignored (the Rust side already caps one message at 4096).
    static let maxPointsPerMark = 20_000
    static let maxMarks = 500

    private(set) var marks: [OverlayMark] = []

    /// Applies a host message. Returns true when the picture changed.
    @discardableResult
    mutating func apply(_ message: HostMessage) -> Bool {
        switch message {
        case let .markBegin(id, tool, color, points):
            marks.removeAll { $0.id == id }
            marks.append(OverlayMark(id: id, tool: tool, colorHex: color, points: Array(points.prefix(Self.maxPointsPerMark))))
            if marks.count > Self.maxMarks { marks.removeFirst(marks.count - Self.maxMarks) }
            return true
        case let .markPoints(id, points):
            guard let i = marks.firstIndex(where: { $0.id == id }) else { return false }
            let room = max(0, Self.maxPointsPerMark - marks[i].points.count)
            marks[i].points.append(contentsOf: points.prefix(room))
            return !points.isEmpty
        case .markEnd:
            return false
        case let .markErase(id):
            let before = marks.count
            marks.removeAll { $0.id == id }
            return marks.count != before
        case .markClear:
            let had = !marks.isEmpty
            marks.removeAll()
            return had
        default:
            return false
        }
    }
}

enum MarkMapping {
    /// How far the eraser tool reaches, in display points (ScreenAnnotationController uses the same order of size).
    static let eraserRadius: CGFloat = 14

    /// `#RRGGBB` to an sRGB colour; nil for anything else.
    static func color(hex: String) -> NSColor? {
        guard hex.count == 7, hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// A unit point on a display of `size` points: (0,0) the top-left corner, (1,1) the bottom-right.
    /// Values outside 0...1 are clamped (a stroke is never drawn off the screen).
    static func point(_ p: UnitPoint, size: CGSize) -> CGPoint {
        CGPoint(x: CGFloat(min(1, max(0, p.x))) * size.width, y: CGFloat(min(1, max(0, p.y))) * size.height)
    }

    static func tool(_ t: HostTool) -> ScreenAnnotationModel.Tool {
        switch t {
        case .pointer: .pointer
        case .pen: .pen
        case .highlighter: .highlighter
        case .arrow: .arrow
        case .eraser: .eraser
        }
    }

    /// What the overlay paints: the board replayed in order onto Greenroom's model. An eraser stroke rubs out
    /// what is under it (the model's own `erase`), a pointer stroke draws nothing.
    @MainActor
    static func replay(_ board: MarkBoard, size: CGSize, into model: ScreenAnnotationModel) {
        model.clear()
        for mark in board.marks {
            let points = mark.points.map { point($0, size: size) }
            switch mark.tool {
            case .eraser:
                for p in points { model.erase(at: p, radius: eraserRadius) }
            case .pointer:
                continue
            default:
                guard !points.isEmpty else { continue }
                model.add(.init(tool: tool(mark.tool), color: color(hex: mark.colorHex) ?? ScreenAnnotationModel.colors[0], points: points))
            }
        }
    }
}
