//
//  RoomWindowResizeRules.swift
//  Greenroom Rooms
//
//  The edges and corners of a popped-out window: which one a point is on, and the frame a drag of it makes. Points are
//  from the window's bottom left; frames and movements are the screen's. Pure.
//

import CoreGraphics
import Foundation

enum RoomWindowResizeRules {
    /// How far in from a side a press still sizes it.
    static let edge: CGFloat = 6
    /// A corner is larger: this far in from both of its sides.
    static let corner: CGFloat = 14

    struct Side: OptionSet, Equatable {
        let rawValue: Int
        static let left = Side(rawValue: 1)
        static let right = Side(rawValue: 2)
        static let bottom = Side(rawValue: 4)
        static let top = Side(rawValue: 8)
    }

    /// Nil: not on an edge.
    static func side(at point: CGPoint, in size: CGSize) -> Side? {
        guard point.x >= 0, point.y >= 0, point.x <= size.width, point.y <= size.height else { return nil }
        func near(_ distance: CGFloat) -> Side {
            var side: Side = []
            if point.x <= distance { side.insert(.left) } else if point.x >= size.width - distance { side.insert(.right) }
            if point.y <= distance { side.insert(.bottom) } else if point.y >= size.height - distance { side.insert(.top) }
            return side
        }
        let corner = near(Self.corner)
        if corner.rawValue & 3 != 0 && corner.rawValue & 12 != 0 { return corner }
        let side = near(edge)
        return side.isEmpty ? nil : side
    }

    /// `start` with `side` moved by `by`: the other sides stay where they are, and it is never under `smallest`.
    static func frame(_ start: CGRect, side: Side, by: CGSize, smallest: CGSize) -> CGRect {
        var frame = start
        if side.contains(.left) {
            frame.size.width = max(smallest.width, (start.width - by.width).rounded())
            frame.origin.x = start.maxX - frame.width
        } else if side.contains(.right) {
            frame.size.width = max(smallest.width, (start.width + by.width).rounded())
        }
        if side.contains(.bottom) {
            frame.size.height = max(smallest.height, (start.height - by.height).rounded())
            frame.origin.y = start.maxY - frame.height
        } else if side.contains(.top) {
            frame.size.height = max(smallest.height, (start.height + by.height).rounded())
        }
        return frame
    }
}
