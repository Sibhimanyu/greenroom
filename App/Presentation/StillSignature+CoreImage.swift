//
//  StillSignature+CoreImage.swift
//  Greenroom
//
//  S16: a CIImage shrunk to the 64x36 signature of `StillRules.swift`. The picture is scaled to 256x144 (Lanczos) and
//  each signature cell averages a 4x4 block of that, the same two steps the page takes (a 256x144 canvas, then blocks).
//

import CoreImage
import Foundation

extension StillSignature {
    private static let renderWidth = 256, renderHeight = 144
    /// One small software-or-GPU context for the signature renders (frames are checked at most ten times a second).
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// nil when the image has no size or could not be rendered.
    static func make(from image: CIImage) -> StillSignature? {
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1, extent.width.isFinite, extent.height.isFinite else { return nil }
        let w = renderWidth, h = renderHeight
        let moved = image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
        let scaled = moved.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / extent.width, y: CGFloat(h) / extent.height), highQualityDownsample: true)
        var bitmap = [UInt8](repeating: 0, count: w * h * 4)
        bitmap.withUnsafeMutableBytes { raw in
            context.render(scaled, toBitmap: raw.baseAddress!, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        // Both pictures take the same road, so their signatures compare cell for cell whichever way up the bitmap is.
        return make(rgba: bitmap, width: w, height: h, rowBytes: w * 4)
    }
}
