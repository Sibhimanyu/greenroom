//
//  StageCropRules.swift
//  Greenroom
//
//  The presenter page shares the whole laptop screen. A slideshow playing full screen on a 16:10 laptop has black bars inside
//  the capture, so the page finds the picture's rectangle and tells the Mac on `control`:
//  `{"type":"crop","x":..,"y":..,"w":..,"h":..}` (fractions of the frame, origin top left). The Mac crops the presenter's
//  picture to it before it is fitted into the slot, so the recording and the Projector match the big screen.
//  Not in Greenroom Rooms (`AppIdentity.edgeRemovalEnabled`): its rooms show the screen whole and its Mac applies no crop.
//  Foundation only; tested in Tests/StageCropRulesTests.swift.
//
import Foundation
import CoreGraphics

enum StageCropRules {
    /// The whole frame, in unit coordinates.
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// A crop smaller than this (either side) is not a picture; it is ignored.
    static let minSide: CGFloat = 0.25
    /// A crop that leaves at least this much of the frame on both sides is the full frame.
    static let fullEnough: CGFloat = 0.995

    /// The message's numbers, cleaned: finite, clamped into the frame, plausible. Anything else (or a crop that keeps
    /// essentially the whole frame) is the full frame, so a bad message can never blank the picture.
    static func validated(x: Double, y: Double, w: Double, h: Double) -> CGRect {
        guard x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return full }
        let x0 = min(1, max(0, x)), y0 = min(1, max(0, y))
        let x1 = min(1, max(0, x + w)), y1 = min(1, max(0, y + h))
        let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        guard rect.width >= minSide, rect.height >= minSide else { return full }
        if rect.width >= fullEnough && rect.height >= fullEnough { return full }
        return rect
    }

    /// The unit rect (top-left origin) as a rect inside `extent`, in the coordinates CoreImage uses (origin bottom left),
    /// rounded to whole pixels. Nil when the rect is the full frame (nothing to do).
    static func pixelRect(for unit: CGRect, in extent: CGRect) -> CGRect? {
        guard unit != full, extent.width > 0, extent.height > 0 else { return nil }
        let x = (extent.minX + unit.minX * extent.width).rounded()
        let w = (unit.width * extent.width).rounded()
        let h = (unit.height * extent.height).rounded()
        let y = (extent.minY + (1 - unit.minY - unit.height) * extent.height).rounded()
        let r = CGRect(x: x, y: y, width: w, height: h).intersection(extent)
        guard !r.isNull, r.width >= 2, r.height >= 2 else { return nil }
        return r
    }
}
