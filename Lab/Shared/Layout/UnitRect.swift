//
//  UnitRect.swift
//  Greenroom
//
//  A rectangle as 0...1 fractions of a canvas: a display's usable area in the layout library, the 16:9 canvas of a
//  shot design (studio-recording R33). Foundation only. It lived in LayoutTemplate.swift; it moved so the shot editor
//  does not need the whole layout library.
//
import Foundation

/// A rectangle as 0...1 fractions of a display's usable area, origin at the
/// TOP-LEFT (the way the editor draws it and the way AX frames are measured).
struct UnitRect: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double

    init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x; self.y = y; self.w = w; self.h = h
    }

    static let full = UnitRect(x: 0, y: 0, w: 1, h: 1)

    /// Equal but for floating-point noise (`5 * (1.0 / 12)` is not `5.0 / 12`): what "unedited" detectors
    /// compare with, never `==`.
    func isClose(to other: UnitRect, tolerance: Double = 1e-9) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
            && abs(w - other.w) <= tolerance && abs(h - other.h) <= tolerance
    }

    var maxX: Double { x + w }
    var maxY: Double { y + h }
    var midX: Double { x + w / 2 }
    var midY: Double { y + h / 2 }

    private enum CodingKeys: String, CodingKey { case x, y, w, h }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(x: (try? c.decodeIfPresent(Double.self, forKey: .x)) ?? 0,
                  y: (try? c.decodeIfPresent(Double.self, forKey: .y)) ?? 0,
                  w: (try? c.decodeIfPresent(Double.self, forKey: .w)) ?? 1,
                  h: (try? c.decodeIfPresent(Double.self, forKey: .h)) ?? 1)
    }
}
