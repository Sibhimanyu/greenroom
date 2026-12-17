//
//  QuestionPlacementRules.swift
//  Greenroom
//
//  Where the question card sits on the room picture and how the slide makes room for it (owner, 2026-12-17: the back rows could not
//  see a card at the bottom, so it is at the TOP). The slide eases down and scales into the space below the card's band, aspect
//  kept, centred, and eases back when the card goes. The Mac's copy of `Rules.slideRoom` in `server/short-link/site/present/rules.js`;
//  the same numbers on the page, the Projector and the recording. Foundation and CoreGraphics only.
//
import CoreGraphics
import Foundation

enum QuestionPlacement {
    /// The card's top margin and the gap under it, percent of the picture's height (rules.js `CARD_LAYOUT.question.top`, `SLIDE_ROOM.gap`).
    static let topPercent = 3.0
    static let gapPercent = 2.0
    /// The slide never gets smaller than this, whatever the card.
    static let minScale = 0.4

    /// How the slide sits: scaled about its top centre, then moved down by `y` (a fraction of the picture's height).
    struct Pose: Equatable {
        var scale: Double
        var y: Double
        static let full = Pose(scale: 1, y: 0)
    }

    /// The band the card occupies at the top, as a fraction of the picture's height: margin, the card's REAL height, a gap.
    static func band(cardHeight: Double, pictureHeight: Double) -> Double {
        let h = pictureHeight > 0 ? max(0, cardHeight) / pictureHeight : 0
        return (topPercent + gapPercent) / 100 + h
    }

    /// The slide's pose for a card `cardHeight` tall on a picture `pictureHeight` tall; `presence` (0 ... 1) is how far the room is made.
    static func slide(cardHeight: Double, pictureHeight: Double, presence: Double = 1) -> Pose {
        let p = min(1, max(0, presence))
        let band = band(cardHeight: cardHeight, pictureHeight: pictureHeight)
        let scale = max(minScale, 1 - band)
        return Pose(scale: 1 + (scale - 1) * p, y: band * p)
    }

    /// The question card's rectangle: a lone card at `x` percent, `w` percent wide, `top` percent down (CoreGraphics, y up).
    static func cardRect(x: Double, w: Double, size: CGSize, height: CGFloat) -> CGRect {
        CGRect(x: CGFloat(x / 100) * size.width, y: size.height - CGFloat(topPercent / 100) * size.height - height,
               width: CGFloat(w / 100) * size.width, height: height)
    }

    /// Where the slide's picture lands (CoreGraphics, y up) in a picture of `size`: the same rectangle the pose describes.
    static func slideRect(_ pose: Pose, size: CGSize) -> CGRect {
        let w = size.width * CGFloat(pose.scale), h = size.height * CGFloat(pose.scale)
        return CGRect(x: (size.width - w) / 2, y: size.height - CGFloat(pose.y) * size.height - h, width: w, height: h)
    }
}
