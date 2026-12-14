//
//  PresenceGeometry.swift
//  Greenroom
//
//  Where a camera sits in the 1920x1080 picture for a recorded camera layer (studio-recording R54). There is no
//  camera bubble on screen any more: this is the maths the Editor's layer edits and the renderer share for OLD
//  recordings (the five numbers of a `PresenceBox`, measured from the top-left like StageRenderer.cameraLayer).
//
import CoreGraphics
import Foundation

/// The five numbers that place the camera, and whether the look is the Cutout (own height and inset, flush with the
/// bottom).
struct PresenceBox: Equatable {
    var widthFraction = 0.25
    var rightInset = ShotStandard.margin       // R71: the standard corner (ShotStandard.cornerCamera)
    var bottomInset = ShotStandard.marginY
    var cutoutHeightFraction = 0.5
    var cutoutRightInset = 0.02
    var isCutout = false
}

enum PresenceGeometry {
    /// The compositor's output size.
    static let defaultCanvas = CGSize(width: 1920, height: 1080)

    /// The ranges the Editor clamps to.
    static let widthFractions: ClosedRange<Double> = 0.08...0.6
    static let insets: ClosedRange<Double> = 0...0.9
    static let cutoutHeights: ClosedRange<Double> = 0.3...1.0

    /// Where the renderer draws the camera, canvas pixels, top-left origin:
    /// the one source of truth for `StageRenderer.cameraLayer` and for the
    /// bubble. `aspect` is the picture's width over height after the shape's
    /// crop (1 for circle and square). Rounded exactly as the renderer does.
    /// `bounds` is where the camera may sit: the drawn content rect while a
    /// screen or window is shown (never the letterbox or pillarbox bars), the
    /// whole canvas when nil. Sizes are still fractions of the canvas; the
    /// box is capped to fit `bounds` and slid inside it.
    static func cameraRect(for box: PresenceBox, aspect: Double, canvas: CGSize, bounds: CGRect? = nil) -> CGRect {
        let a = max(aspect, 0.1)
        let W = canvas.width, H = canvas.height
        let b = bounds ?? CGRect(origin: .zero, size: canvas)
        if box.isCutout {
            // layoutCutout: flush with the bottom of the bounds, own height and inset.
            let h = min(H * box.cutoutHeightFraction, b.height, b.width / a), w = h * a
            return CGRect(x: inside(W - W * box.cutoutRightInset - w, size: w, from: b.minX, to: b.maxX), y: b.maxY - h, width: w, height: h)
        }
        // positionBubble: the box has the picture's own aspect.
        let boxW = min(W * box.widthFraction, b.height * a, b.width).rounded()
        let boxH = (boxW / a).rounded()
        return CGRect(x: inside((W - W * box.rightInset - boxW).rounded(), size: boxW, from: b.minX, to: b.maxX),
                      y: inside((H - H * box.bottomInset - boxH).rounded(), size: boxH, from: b.minY, to: b.maxY),
                      width: boxW, height: boxH)
    }

    /// `origin` moved so that `size` fits in from...to (pinned to `from` when it cannot).
    private static func inside(_ origin: Double, size: Double, from: Double, to: Double) -> Double {
        max(from, min(origin, to - size))
    }
}
