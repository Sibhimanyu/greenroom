//
//  CameraShapeDrawing.swift
//  Greenroom
//
//  Draws your camera as a Circle or a Cutout where it sits over something in the recording (docs/specs/studio-recording.md,
//  R60.2, R60.3). One or two pictures: a circle each (face area, centre crop), or each person alone with no background
//  and a soft shadow. Rounded is the standard framed picture and stays in `ShotDrawing`. Never used for Zoom's picture.
//
import CoreImage
import CoreVideo
import Foundation

enum CameraShapeDrawing {
    /// One camera in the shape: `look` is the picture with its look (Blur or Image behind you), `raw` the plain camera
    /// the cutout is made from, `mask` the person mask for `raw` (nil is no mask).
    struct Piece {
        var look: CIImage
        var raw: CIImage
        var mask: CVPixelBuffer?
    }

    /// `box` is the camera's box in the picture (Core Image space); `scale` the picture's scale against the program (borders).
    /// `wholeHeight` (rooms): a cutout keeps all the camera sees from top to bottom; off, it is enlarged (R60.2).
    static func draw(_ shape: RecordingCameraShape, pieces: [Piece], in box: CGRect, canvas: CGRect, scale: CGFloat,
                     wholeHeight: Bool = false) -> CIImage? {
        switch shape {
        case .rounded: return nil
        case .circle: return circles(pieces, slots: CameraShapeRules.slots(.circle, in: box, canvas: canvas, count: pieces.count), scale: scale)
        case .cutout: return cutouts(pieces, slots: CameraShapeRules.slots(.cutout, in: box, canvas: canvas, count: pieces.count),
                                     scale: scale, wholeHeight: wholeHeight)
        }
    }

    private static func circles(_ pieces: [Piece], slots: [CGRect], scale: CGFloat) -> CIImage? {
        var out: CIImage?
        for (piece, slot) in zip(pieces, slots) {
            // Centre crop to the square: the face is usually mid-frame; the picture is never stretched.
            let drawn = PictureKit.framed(PictureKit.fill(piece.look, in: slot), in: slot,
                                          canvasHeight: DirectorRules.programSize.height * scale, radius: slot.width / 2, border: true)
            out = out.map { drawn.composited(over: $0) } ?? drawn
        }
        return out
    }

    private static func cutouts(_ pieces: [Piece], slots: [CGRect], scale: CGFloat, wholeHeight: Bool) -> CIImage? {
        var out: CIImage?
        for (piece, slot) in zip(pieces, slots) {
            guard let mask = piece.mask else { return nil }
            let person = CameraEffects.cutout(piece.raw, maskBuffer: mask)
            let place = wholeHeight ? CameraShapeRules.wholeHeight(person.extent.size, in: slot) : CameraShapeRules.zoomedSlot(slot)
            let placed = PictureKit.fill(person, in: place).cropped(to: slot)
            // A soft shadow from the person's own outline, so a light shirt still reads over a light slide.
            let shade = placed.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.5),
            ])
            // A camera narrower than its box is not stretched out to the box's sides: its edge would smear across.
            let spread = wholeHeight && placed.extent.width < slot.width - 1 ? shade : shade.clampedToExtent()
            let shadow = spread
            .applyingGaussianBlur(sigma: Double(max(2, 7 * scale)))
            .transformed(by: CGAffineTransform(translationX: 0, y: -max(1, 3 * scale)))
            .cropped(to: slot)
            let drawn = placed.composited(over: shadow)
            out = out.map { drawn.composited(over: $0) } ?? drawn
        }
        return out
    }
}
