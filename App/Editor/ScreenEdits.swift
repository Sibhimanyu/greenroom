//
//  ScreenEdits.swift
//  Greenroom
//
//  The drawing half of the screen edits (docs/specs/editor-layers.md R13, R14; rules `TakeEditRules`): the screen layer's
//  picture zoomed and blurred BEFORE it is placed in its box, so the camera, drawn after it, is never touched. Core Image only
//  (the tests render a synthetic picture with it).
//
import CoreGraphics
import CoreImage
import Foundation

enum ScreenEditsDrawing {
    /// `screen` (origin anywhere) with the zoom applied (the picture becomes that part of itself) and each blur laid over its
    /// region, where the region lies on the screen as `box` (program space, top-left origin) draws it.
    static func apply(_ edits: ScreenEdits, to screen: CIImage, box: CGRect, canvas: CGSize) -> CIImage {
        guard !edits.isEmpty else { return screen }
        var image = origin(screen)
        if let zoom = edits.zoom {
            let size = image.extent.size
            let part = coreImageRect(zoom.rect(in: size).integral.intersection(CGRect(origin: .zero, size: size)), height: size.height)
            if part.width >= 1, part.height >= 1 { image = origin(image.cropped(to: part)) }
        }
        let size = image.extent.size
        let full = CGRect(origin: .zero, size: size)
        let scale = size.width / 1920
        for blur in edits.blurs {
            guard let region = TakeEditRules.screenSourceRect(region: blur.region, box: box, canvas: canvas, source: size)
            else { continue }
            let rect = coreImageRect(region.integral.intersection(full), height: size.height)
            guard rect.width >= 1, rect.height >= 1 else { continue }
            let changed: CIImage
            switch blur.style {
            case .blur:
                changed = image.clampedToExtent().applyingGaussianBlur(sigma: (6 + blur.strength * 54) * scale)
            case .pixelate:
                changed = image.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                    kCIInputScaleKey: (6 + blur.strength * 42) * scale,
                    kCIInputCenterKey: CIVector(x: rect.minX, y: rect.minY),
                ])
            }
            image = changed.cropped(to: rect).composited(over: image)
        }
        return image
    }

    /// Core Image's rect (bottom-left origin) of a top-left rect in a picture of height `height`.
    static func coreImageRect(_ rect: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func origin(_ image: CIImage) -> CIImage {
        let e = image.extent
        return e.origin == .zero ? image : image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }
}
