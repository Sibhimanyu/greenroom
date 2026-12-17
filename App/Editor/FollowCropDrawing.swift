//
//  FollowCropDrawing.swift
//  Greenroom
//
//  Follow person (docs/specs/editor-layers.md R21): cuts the crop of a camera picture that `TakeEditRules.resolve` gives for a
//  moment, in the shape of the box it will be drawn in, so the picture that `ShotDrawing` places already has that shape and
//  is filled, never letterboxed. Core Image only. The decisions (adapting the saved crop to the box, the zoom limit) are
//  `FollowRules`.
//
import CoreImage
import Foundation

enum FollowCropDrawing {
    /// `image` cropped to `crop` (fractions of the picture, top-left origin), adapted to a box of `boxSize` pixels: the same
    /// shape as the box, never enlarged past the zoom limit, inside the picture. Moved to the origin.
    static func apply(_ crop: FollowBox, to image: CIImage, boxSize: CGSize, circle: Bool = false) -> CIImage {
        let e = image.extent
        guard e.width > 1, e.height > 1, boxSize.width > 1, boxSize.height > 1 else { return image }
        let side = min(boxSize.width, boxSize.height)
        let size = circle ? CGSize(width: side, height: side) : boxSize
        let a = FollowRules.adapted(crop, source: (Double(e.width), Double(e.height)), aspect: Double(size.width / size.height),
                                    outputWidth: Double(size.width))
        let rect = CGRect(x: e.minX + a.x * e.width, y: e.minY + (1 - a.y - a.h) * e.height, width: a.w * e.width, height: a.h * e.height)
        return image.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }
}
