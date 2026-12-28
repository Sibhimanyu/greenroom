//
//  HelperCalibrationPainter.swift
//
//  Draws the calibration dot, the "4 of 9" line and the observer's laser pointer into the current graphics context, which must have a top-left origin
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
            // The "4 of 9" line: ink on a white pill, so it reads on the dim over any screen.
            let text = NSAttributedString(string: GazeRules.counterLine(index: dot.index, total: dot.total, canSkip: scene.canSkip, leadIn: dot.leadIn), attributes: [
                .font: LabFont.named(LabTextSize.body.rawValue, weight: LabFont.value(.semibold)), .foregroundColor: NSColor(LabColor.ink),
            ])
            let words = text.size()
            let pill = NSRect(x: ((size.width - words.width) / 2 - 18).rounded(), y: size.height - 58, width: (words.width + 36).rounded(.up), height: 38)
            NSColor(LabColor.surface).setFill()
            NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
            text.draw(at: CGPoint(x: pill.minX + 18, y: pill.minY + ((pill.height - words.height) / 2).rounded()))
        }
    }
}

/// The observer's laser pointer: a lime dot (`--accent-lime`, a fill) with a white edge and a thin dark one outside it,
/// so it shows on a white page as well as a dark one; a short fading trail, and a ring that opens where they click.
enum PointerPainter {
    static let dotRadius: CGFloat = 8, glowRadius: CGFloat = 18

    static func draw(_ frame: PointerTrail.Frame, in size: CGSize) {
        let lime = CalibrationPainter.colour(GazeRules.Dot.lime)
        func dark(_ alpha: CGFloat) -> NSColor { NSColor.black.withAlphaComponent(alpha) }
        func at(_ x: Double, _ y: Double) -> CGPoint { MarkMapping.point(UnitPoint(x: x, y: y), size: size) }
        func circle(_ c: CGPoint, _ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
        func stroke(_ path: NSBezierPath, _ colour: NSColor, _ width: CGFloat) { path.lineWidth = width; colour.setStroke(); path.stroke() }
        for (a, b) in zip(frame.trail, frame.trail.dropFirst()) {
            let line = NSBezierPath()
            line.move(to: at(a.x, a.y)); line.line(to: at(b.x, b.y))
            line.lineCapStyle = .round
            stroke(line, lime.withAlphaComponent(0.85 * CGFloat(a.alpha).squareRoot()), 4 + 8 * CGFloat(b.alpha))
        }
        for r in frame.ripples {
            let fade = CGFloat(1 - r.progress)
            let ring = circle(at(r.x, r.y), 10 + 34 * CGFloat(r.progress))
            stroke(ring, dark(0.25 * fade), 5)
            stroke(ring, lime.withAlphaComponent(fade), 3)
        }
        guard let head = frame.head else { return }
        let c = at(head.x, head.y), alpha = CGFloat(head.alpha)
        lime.withAlphaComponent(0.28 * alpha).setFill(); circle(c, glowRadius).fill()
        stroke(circle(c, dotRadius + 2), dark(0.4 * alpha), 1.5)
        lime.withAlphaComponent(alpha).setFill(); circle(c, dotRadius).fill()
        stroke(circle(c, dotRadius), NSColor.white.withAlphaComponent(alpha), 2)
    }
}
