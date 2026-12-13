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
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// `first` is the main camera (nil when it has no picture: the second fills the canvas alone), `second` the other.
    /// `size` is the canvas in pixels; the standard look of ShotStandard (rounded 0.2, thin border) frames the small one.
    /// R55: fill when the shapes match, else the whole picture over its own blur (an upright phone is never cut off).
    private static func place(_ image: CIImage, in rect: CGRect) -> CIImage {
        PictureFitRules.way(source: image.extent.size, box: rect.size, wantsFill: true) == .fill
            ? ShotDrawing.fill(image, in: rect) : ShotDrawing.fitOverBlur(image, in: rect)
    }

    static func twoCameras(first: CIImage?, second: CIImage, arrangement: CameraArrangement, size: CGSize) -> CIImage {
        let canvas = CGRect(origin: .zero, size: size)
        let ink = CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue,
                                         colorSpace: sRGB)!).cropped(to: canvas)
        guard let first else { return place(second, in: canvas).composited(over: ink) }
        func rect(_ u: UnitRect) -> CGRect {
            CGRect(x: u.x * size.width, y: size.height - (u.y + u.h) * size.height, width: u.w * size.width, height: u.h * size.height)
        }
        let rects = arrangement.rects
        var out = place(first, in: rect(rects.first)).composited(over: ink)
        let small = rect(rects.second)
        var drawn = place(second, in: small)
        if arrangement.secondIsFramed {
            drawn = ShotDrawing.framed(drawn, in: small, scale: size.width / DirectorRules.programSize.width,
                                       radius: CGFloat(ShotStandard.radius) * min(small.width, small.height) / 2, border: true)
        }
        out = drawn.composited(over: out)
        return out.cropped(to: canvas)
    }
}
