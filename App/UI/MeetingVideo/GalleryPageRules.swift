//
//  GalleryPageRules.swift
//  Greenroom
//
//  How many people one Gallery page holds and the tier they draw at: ONE rule
//  for the Meeting window's Gallery and the separate Gallery view window.
//  Pure (no SDK, no AppKit). Spec: docs/specs/meeting-window-layout.md R2, R2a;
//  docs/specs/video-subscriptions.md R5.1, R5.5.
//
//  Owner decision, 2026-11-30: on a big monitor show as many people at once as
//  fit, up to what Zoom's video budget allows (about 16 at 180p, up to 34 at
//  90p), not name-only tiles.
//
import CoreGraphics
import Foundation

enum GalleryPage {
    struct Choice: Equatable {
        var count: Int
        var tier: VideoTier
    }

    /// Page sizes, in steps so a page does not change by one on every few
    /// pixels of resize. Up to 12 these are the old table; 34 is the budget's
    /// ceiling (34 units at 90p).
    static let steps = [1, 2, 4, 6, 9, 12, 16, 20, 25, 30, 34]

    /// The smallest tile a face and a name label stay legible in.
    static let minTile = CGSize(width: 260, height: 150)

    /// The largest step the grid holds at the minimum tile (R2, R2a). A grid with
    /// no width or no height gives 9.
    static func layoutLimit(size: CGSize) -> Int {
        guard size.width > 0, size.height > 0 else { return 9 }
        let fits = Int(size.width / minTile.width) * Int(size.height / minTile.height)
        return steps.last { $0 <= fits } ?? 1
    }

    /// The tier `count` tiles draw at: the tile's own tier, or 90p when `count`
    /// at 180p would need more than the free units.
    static func tier(natural: VideoTier, count: Int, freeUnits: Int) -> VideoTier {
        natural == .p90 || count * VideoTier.p180.sharedUnits <= freeUnits ? natural : .p90
    }

    /// People per page and their tier. `size` is the grid in points; `scale` the
    /// factor from the grid's points to the pixels the tier is judged in (the
    /// backing scale for view windows; 1 for the Meeting window, whose elements are
    /// sized in points); `freeUnits` is VideoBudget.smallUnitsFree(used:) for
    /// everything that outranks the Gallery (R5.1). Never above the free units,
    /// never below one.
    static func choose(size: CGSize, scale: CGFloat, freeUnits: Int) -> Choice {
        let limit = layoutLimit(size: size)
        for count in steps.reversed() where count <= limit {
            let tileHeight = MeetingVideoLayout.gridShape(count: count, in: size).h
            let natural = VideoBudget.galleryTier(tileHeightPixels: tileHeight * scale)
            let t = tier(natural: natural, count: count, freeUnits: freeUnits)
            if count * t.sharedUnits <= freeUnits { return Choice(count: count, tier: t) }
        }
        return Choice(count: 1, tier: .p90)
    }
}
