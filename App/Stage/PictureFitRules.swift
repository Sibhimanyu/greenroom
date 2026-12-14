//
//  PictureFitRules.swift
//  Greenroom
//
//  How a camera picture fills its box (docs/specs/studio-recording.md, R55). A face box fills its box when the
//  picture has about the same shape; a picture of another shape (a phone held upright in a wide box) is shown whole,
//  centred, over a blurred, darkened copy of itself, never cut off. Screens always fit. Foundation only.
//
import CoreGraphics
import Foundation

enum PictureFitRules {
    enum Way: Equatable { case fill, fit, fitOverBlur }

    /// Fill crops at most this much of the picture's shape (a 4:3 camera, 1.33, still fills a 16:9 box; an upright 9:16
    /// phone does not).
    static let fillTolerance: CGFloat = 1.4

    /// R61.9 (revised, owner 2026-12-14: "the screen in the recording is getting cut off"): a screen is never cropped. It
    /// fills its box only when the shapes match (within 2%, rounding); otherwise, 16:10 and 3:2 included, it is shown whole
    /// over a blurred copy of itself, so the menu bar and the Dock stay in. Never plain bars.
    static let screenFillTolerance: CGFloat = 1.02

    static func screenWay(source: CGSize, box: CGSize) -> Way {
        guard source.width > 0, source.height > 0, box.width > 0, box.height > 0 else { return .fill }
        let a = source.width / source.height, b = box.width / box.height
        return max(a, b) / min(a, b) <= screenFillTolerance ? .fill : .fitOverBlur
    }

    static func way(source: CGSize, box: CGSize, wantsFill: Bool) -> Way {
        guard wantsFill else { return .fit }
        guard source.width > 0, source.height > 0, box.width > 0, box.height > 0 else { return .fill }
        let a = source.width / source.height, b = box.width / box.height
        return max(a, b) / min(a, b) <= fillTolerance ? .fill : .fitOverBlur
    }
}
