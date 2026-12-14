//
//  CameraPictureDrawing.swift
//  Greenroom
//
//  Draws the camera picture when it is two cameras (docs/specs/studio-recording.md, R49.1): both on one 16:9 canvas,
//  side by side or the second one small in a corner. The same drawing feeds Zoom (`ChannelCompositor`) and every
//  scene's "My camera" box (`ShotDrawing`), so they always agree. One camera is not drawn here: it is the camera
//  (with its look) as it comes.
//

import CoreImage
import Foundation

enum CameraPictureDrawing {
    /// `first` is the main camera (nil when it has no picture: the second fills the canvas alone), `second` the other.
    /// `size` is the canvas in pixels; the standard look (`PictureLook`: rounded, thin border) frames the small one.
    /// R55/R71: fill when the shapes match, else the whole picture over its own blur (an upright phone is never cut off).
    static func twoCameras(first: CIImage?, second: CIImage, arrangement: CameraArrangement, size: CGSize) -> CIImage {
        let canvas = CGRect(origin: .zero, size: size)
        let ink = PictureKit.backdrop(canvas)
        guard let first else { return PictureKit.placeCamera(second, in: canvas).composited(over: ink) }
        func rect(_ u: UnitRect) -> CGRect {
            CGRect(x: u.x * size.width, y: size.height - (u.y + u.h) * size.height, width: u.w * size.width, height: u.h * size.height)
        }
        let rects = arrangement.rects
        let big = rect(rects.first)
        var placed = PictureKit.placeCamera(first, in: big)
        if arrangement.firstIsFramed { placed = PictureKit.framedStandard(placed, in: big, canvasHeight: size.height) }
        var out = placed.composited(over: ink)
        let small = rect(rects.second)
        var drawn = PictureKit.placeCamera(second, in: small)
        if arrangement.secondIsFramed || arrangement.firstIsFramed { drawn = PictureKit.framedStandard(drawn, in: small, canvasHeight: size.height) }
        out = drawn.composited(over: out)
        return out.cropped(to: canvas)
    }
}
