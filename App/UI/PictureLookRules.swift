//
//  PictureLookRules.swift
//  Greenroom
//
//  R71 (previews): the numbers a SwiftUI drawing of a picture reads, so the Home preview, the scene editor, scene cards
//  and thumbnails look like the recording: radius from the box's own size, border from the whole picture's height,
//  flush boxes square without border, a picture of another shape fitted over a blur. The values are `PictureLook`'s,
//  the flush/overlay rule is `ShotStandard`'s, the fit is `PictureFitRules`. Foundation and CoreGraphics only.
//

import CoreGraphics
import Foundation

enum PictureLookRules {
    struct BoxLook: Equatable {
        var radius: CGFloat
        /// 0 = no border (flush and overlay boxes).
        var borderWidth: CGFloat
    }

    /// The look of the box `rect` (a fraction of the picture) inside a picture of size `canvas`.
    static func boxLook(rect: UnitRect, canvas: CGSize, overlay: Bool = false) -> BoxLook {
        let flush = overlay || ShotStandard.isFlush(rect)
        let box = CGSize(width: rect.w * canvas.width, height: rect.h * canvas.height)
        return BoxLook(radius: PictureLook.cornerRadius(box: box, flush: flush),
                       borderWidth: flush ? 0 : PictureLook.borderWidthUnclamped(canvasHeight: canvas.height))
    }

    enum Subject { case camera, screen }

    /// Fill, or the whole picture over its blurred copy; never bars.
    static func way(_ subject: Subject, source: CGSize, box: CGSize) -> PictureFitRules.Way {
        switch subject {
        case .camera: return PictureFitRules.way(source: source, box: box, wantsFill: true)
        case .screen: return PictureFitRules.screenWay(source: source, box: box)
        }
    }
}
