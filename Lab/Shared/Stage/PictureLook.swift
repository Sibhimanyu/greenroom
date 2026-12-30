//
//  PictureLook.swift
//  Greenroom
//
//  R71 (owner, 2026-12-14: "recording, layouts, sending to meeting each seems to change in the format that they use. one
//  uses plain bg, one uses corner radius, one uses blur effect. we have to make all uniform"): the ONE look of every
//  picture Greenroom draws, wherever it is drawn: the recording, Record mode, the camera Zoom gets, the Stage, the Home
//  previews, the scene editor, scene cards and thumbnails, and takes recomposed in Edit. Every drawing path reads its
//  numbers here; none keeps its own. Sizes are given for any picture size, so a 1080p frame and a 160 pt thumbnail agree.
//  Which box is square or rounded is still `ShotStandard` (flush = square, inside the canvas = rounded and framed); how a
//  picture fits a box of another shape is still `PictureFitRules`. Foundation and CoreGraphics only.
//

import CoreGraphics
import Foundation

enum PictureLook {
    /// The one backdrop behind every box and every letterbox: Ink (`StageFrame.ink`, DESIGN.md `--ink`). Never black,
    /// never a blurred share.
    static let backdrop = ShotColour.ink.rgb

    /// The corner rounding of a box inside the canvas, in the picture's own units: `ShotStandard.radius` of half the
    /// box's shorter side. Zero for a flush box.
    static func cornerRadius(box: CGSize, flush: Bool = false) -> CGFloat {
        flush ? 0 : CGFloat(ShotStandard.radius) * min(box.width, box.height) / 2
    }

    /// The border of a box inside the canvas: white at 85%, 3 px on a 1080-high picture, scaled with the picture
    /// (never under 1 unit). `canvasHeight` is the height of the whole picture the box sits in.
    static let borderWhite: CGFloat = 0.85
    static func borderWidth(canvasHeight: CGFloat) -> CGFloat { max(1, 3 * canvasHeight / 1080) }
    /// The same border for a SwiftUI drawing of the picture, which may be thinner than one point (a thumbnail).
    static func borderWidthUnclamped(canvasHeight: CGFloat) -> CGFloat { 3 * canvasHeight / 1080 }

    /// Fit over blur (R55, R61.9): the picture whole, centred, over a copy of itself that fills the box, blurred by
    /// 1/40 of the box's longer side, darkened and a little desaturated. The one treatment for a picture of another shape,
    /// cameras and screens alike; never plain bars.
    static func blurRadius(box: CGSize) -> CGFloat { max(box.width, box.height) / 40 }
    static let blurBrightness: CGFloat = -0.18
    static let blurSaturation: CGFloat = 0.8

    /// The card shown when a box has no picture (a camera off, nobody there): flat Ink to the box's own edges, the name
    /// in white semibold centred. No inset plate with corners of its own (owner, 2026-12-14: it reads as padding and a
    /// radius the box does not have).
    static func cardFontSize(box: CGSize) -> CGFloat { max(8, min(box.height * 0.09, box.width * 0.08)) }

    /// The corner camera over a screen (Share + camera, Me while sharing, Record mode's corner piece, two cameras' corner):
    /// one place for all of them, `ShotStandard.cornerCamera`.
    static var cornerCamera: UnitRect { ShotStandard.cornerCamera }
}
