//
//  LabBrandMark.swift
//
//  The Greenroom mark (Branding/greenroom-mark), drawn: the G with the person in deep green, the head in lime.
//

import SwiftUI

struct LabBrandMark: View {
    var height: CGFloat = 25

    var body: some View {
        ZStack {
            LabMarkBody().fill(LabColor.act)
            LabMarkHead().fill(LabColor.live)
        }
        .frame(width: height * 0.965, height: height)
        .accessibilityHidden(true)
    }
}

/// The mark is drawn in a 965 × 1000 box.
private func markPoint(_ rect: CGRect, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
    CGPoint(x: rect.minX + x / 965 * rect.width, y: rect.minY + y / 1000 * rect.height)
}

private struct LabMarkBody: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { markPoint(r, x, y) }
        var path = Path()
        path.move(to: p(0, 240))
        path.addCurve(to: p(240, 0), control1: p(0, 107.452), control2: p(107.452, 0))
        path.addLine(to: p(585, 0))
        path.addCurve(to: p(655, 70), control1: p(623.66, 0), control2: p(655, 31.34))
        path.addLine(to: p(655, 165))
        path.addCurve(to: p(585, 235), control1: p(655, 203.66), control2: p(623.66, 235))
        path.addLine(to: p(275, 235))
        path.addCurve(to: p(235, 275), control1: p(252.909, 235), control2: p(235, 252.909))
        path.addLine(to: p(235, 725))
        path.addCurve(to: p(275, 765), control1: p(235, 747.091), control2: p(252.909, 765))
        path.addLine(to: p(690, 765))
        path.addCurve(to: p(730, 725), control1: p(712.091, 765), control2: p(730, 747.091))
        path.addLine(to: p(730, 598.419))
        path.addCurve(to: p(705.637, 578.901), control1: p(730, 585.614), control2: p(718.134, 576.107))
        path.addLine(to: p(552.27, 613.182))
        path.addCurve(to: p(468.686, 560.138), control1: p(514.541, 621.616), control2: p(477.119, 597.867))
        path.addCurve(to: p(521.73, 476.554), control1: p(460.252, 522.409), control2: p(484.001, 484.987))
        path.addLine(to: p(726.768, 430.722))
        path.addCurve(to: p(733.312, 430), control1: p(728.916, 430.242), control2: p(731.111, 430))
        path.addLine(to: p(910, 430))
        path.addCurve(to: p(965, 485), control1: p(940.376, 430), control2: p(965, 454.624))
        path.addLine(to: p(965, 860))
        path.addCurve(to: p(825, 1000), control1: p(965, 937.32), control2: p(902.32, 1000))
        path.addLine(to: p(240, 1000))
        path.addCurve(to: p(0, 760), control1: p(107.452, 1000), control2: p(0, 892.548))
        path.closeSubpath()
        return path
    }
}

private struct LabMarkHead: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { markPoint(r, x, y) }
        var path = Path()
        path.move(to: p(730, 230))
        path.addCurve(to: p(805, 155), control1: p(730, 188.579), control2: p(763.579, 155))
        path.addLine(to: p(890, 155))
        path.addCurve(to: p(965, 230), control1: p(931.421, 155), control2: p(965, 188.579))
        path.addLine(to: p(965, 315))
        path.addCurve(to: p(890, 390), control1: p(965, 356.421), control2: p(931.421, 390))
        path.addLine(to: p(805, 390))
        path.addCurve(to: p(730, 315), control1: p(763.579, 390), control2: p(730, 356.421))
        path.closeSubpath()
        return path
    }
}
