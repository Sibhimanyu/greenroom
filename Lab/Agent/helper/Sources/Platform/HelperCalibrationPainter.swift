//
//  HelperCalibrationPainter.swift
//
//  Draws the calibration dot and the "4 of 9" line into the current graphics context, which must have a top-left origin
//  (a flipped NSView, or the off-screen render's flipped image). One function, used by the overlay's view and by
//  `HelperCardRender`, so the render shows what the screen shows. The dim is not drawn here: it is its own layer
//  (`CalibrationScrimView`) so it can fade.
//
import AppKit

enum CalibrationPainter {
    static func colour(_ rgb: Int, alpha: Double = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }

    static func draw(_ scene: CalibrationScene, in size: CGSize) {
        typealias D = GazeRules.Dot
        if let dot = scene.dot {
            let c = CGPoint(x: size.width * dot.x, y: size.height * dot.y)
            func circle(_ radius: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)) }
            let lime = D.diameter / 2, ring = lime + D.ringWidth
            colour(D.lime, alpha: D.haloAlpha).setFill(); circle(ring + D.haloWidth).fill()
            colour(D.deep).setFill(); circle(ring).fill()
            colour(D.lime).setFill(); circle(lime).fill()
            colour(D.white).setFill(); circle(GazeRules.centreDiameter(progress: dot.progress) / 2).fill()
        }
        if let dot = scene.dot {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let text = NSAttributedString(string: GazeRules.counterLine(index: dot.index, total: dot.total, canSkip: scene.canSkip), attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: colour(CardRules.Palette.white, alpha: CardRules.Palette.secondaryAlpha), .paragraphStyle: style,
            ])
            text.draw(in: NSRect(x: 0, y: size.height - 40, width: size.width, height: 18))
        }
    }
}
