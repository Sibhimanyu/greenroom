//
//  IslandShape.swift
//  Greenroom
//
//  The black island’s silhouette, shared by the everyday pill and the rooms island.
//

import SwiftUI

// MARK: - The island's shape

/// The island's silhouette: the top edge runs flareRadius past each side and
/// curves concavely down into the body (like the notch's own inverse corners),
/// then straight down and round the bottom corners. The rect is body + flare
/// each side; flare 0 gives a plain bottom-rounded body.
struct IslandShape: Shape {
    var flareRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { flareRadius }
        set { flareRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let f = max(0, min(flareRadius, rect.width / 4))
        let left = rect.minX + f, right = rect.maxX - f
        let r = max(0, min(bottomRadius, (right - left) / 2, rect.height - f))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // Right ear: concave quarter circle, centre outside the body.
        p.addQuadCurve(to: CGPoint(x: right, y: rect.minY + f),
                       control: CGPoint(x: right, y: rect.minY))
        p.addLine(to: CGPoint(x: right, y: rect.maxY - r))
        p.addArc(center: CGPoint(x: right - r, y: rect.maxY - r), radius: r,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: left + r, y: rect.maxY))
        p.addArc(center: CGPoint(x: left + r, y: rect.maxY - r), radius: r,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: left, y: rect.minY + f))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY),
                       control: CGPoint(x: left, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
