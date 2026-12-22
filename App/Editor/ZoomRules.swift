//
//  ZoomRules.swift
//  Greenroom
//
//  The auto zoom as one pure function (docs/specs/editor-redesign.md, "Preview matches export" PV1): which part of the
//  picture is shown at a moment, and the way there and back for a point or a box. `EffectsRenderer` draws the saved
//  video with it, and the editor's viewer places and reads blur, text, arrows and the layer boxes with it.
//

import CoreGraphics
import Foundation

struct ZoomWindow: Equatable {
    /// The part of the picture that fills the frame, in fractions of the picture (top-left origin).
    let window: CGRect

    static let identity = ZoomWindow(window: CGRect(x: 0, y: 0, width: 1, height: 1))

    var isIdentity: Bool { window == ZoomWindow.identity.window }
    /// How much bigger things are drawn.
    var scale: CGFloat { window.width > 0 ? 1 / window.width : 1 }

    // MARK: what the export draws

    /// Smoothstep between the keyframes around `t` (`sorted` is in time order): where the camera looks and how close.
    static func sample(_ sorted: [EditedEffects.ZoomKeyframe], at t: Double) -> (center: CGPoint, scale: Double)? {
        guard let first = sorted.first, let last = sorted.last else { return nil }
        if t <= first.t { return (first.center, first.scale) }
        if t >= last.t { return (last.center, last.scale) }
        for index in 1..<sorted.count where t <= sorted[index].t {
            let a = sorted[index - 1]
            let b = sorted[index]
            let span = b.t - a.t
            let raw = span > 0.0001 ? (t - a.t) / span : 1
            let eased = raw * raw * (3 - 2 * raw)   // smoothstep
            let center = CGPoint(
                x: a.center.x + (b.center.x - a.center.x) * eased,
                y: a.center.y + (b.center.y - a.center.y) * eased)
            return (center, a.scale + (b.scale - a.scale) * eased)
        }
        return (last.center, last.scale)
    }

    /// The part of a picture of `size` shown when looking at `center` (in the same units and the same origin as the
    /// picture) `scale` times closer: never past an edge. Nil when there is no zoom to speak of.
    static func visibleRect(center: CGPoint, scale: Double, size: CGSize) -> CGRect? {
        guard scale > 1.001 else { return nil }
        let visibleW = size.width / scale
        let visibleH = size.height / scale
        let cx = min(max(center.x, visibleW / 2), size.width - visibleW / 2)
        let cy = min(max(center.y, visibleH / 2), size.height - visibleH / 2)
        return CGRect(x: cx - visibleW / 2, y: cy - visibleH / 2, width: visibleW, height: visibleH)
    }

    /// The window at final time `t`; `identity` outside a zoom, and for nil (an instant that is cut).
    static func at(_ t: Double?, sorted: [EditedEffects.ZoomKeyframe]) -> ZoomWindow {
        guard let t, let s = sample(sorted, at: t),
              let rect = visibleRect(center: s.center, scale: s.scale, size: CGSize(width: 1, height: 1))
        else { return .identity }
        return ZoomWindow(window: rect)
    }

    // MARK: there and back (fractions, top-left)

    /// A point of the picture -> where it is seen.
    func zoomed(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - window.minX) / window.width, y: (p.y - window.minY) / window.height)
    }

    /// A point seen -> the point of the picture that is there.
    func unzoomed(_ p: CGPoint) -> CGPoint {
        CGPoint(x: window.minX + p.x * window.width, y: window.minY + p.y * window.height)
    }

    /// Boxes keep their signed size: an arrow's rect is tail to tip.
    func zoomed(_ r: CGRect) -> CGRect {
        CGRect(origin: zoomed(r.origin),
               size: CGSize(width: r.size.width / window.width, height: r.size.height / window.height))
    }

    func unzoomed(_ r: CGRect) -> CGRect {
        CGRect(origin: unzoomed(r.origin),
               size: CGSize(width: r.size.width * window.width, height: r.size.height * window.height))
    }
}
