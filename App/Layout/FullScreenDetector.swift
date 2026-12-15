//
//  FullScreenDetector.swift
//  Greenroom
//
//  Is a display showing another app's full-screen window? Pure and Foundation only: the AppKit side
//  (`DesktopLanding.swift`) reads CGWindowListCopyWindowInfo(.optionOnScreenOnly) and, when Accessibility
//  is granted, each candidate's AXFullScreen, and hands over plain values. Public APIs only; the other app
//  is never taken out of full screen.
//
//  What counts: a layer-0 window of another app that fills the display (the notch's strip allowed for),
//  or two or more windows side by side that together do (Split View). A window that is only maximised
//  (it sits below the menu bar) does not count. With Accessibility, AXFullScreen decides: true accepts a
//  window whose top is within the notch's strip, false rejects whatever its geometry says.
//
import CoreGraphics
import Foundation

/// One on-screen window as the window list reports it. `bounds` is in the window list's own space (global,
/// top left origin), the same space as `DisplaySnapshot.frame`.
struct WindowSnapshot: Equatable {
    var pid: Int32
    var layer: Int
    var bounds: CGRect
    var alpha: Double = 1
    /// AXFullScreen when Accessibility could read it, else nil.
    var axFullScreen: Bool? = nil
}

struct DisplaySnapshot: Equatable {
    var frame: CGRect
    /// The notch's strip at the top (`NSScreen.safeAreaInsets.top`), 0 without one.
    var safeAreaTop: CGFloat = 0
}

enum FullScreenDetector {

    static let tolerance: CGFloat = 3
    /// Split View's divider.
    static let dividerGap: CGFloat = 12
    static let tooSmallToTile: CGFloat = 0.2

    /// Does `display` show a full-screen app? `separateSpaces` is `NSScreen.screensHaveSeparateSpaces`:
    /// with it off one Space spans every display, so a full-screen app anywhere answers for all of them.
    static func isShowingFullScreenApp(_ display: DisplaySnapshot, among displays: [DisplaySnapshot], separateSpaces: Bool,
                                       windows: [WindowSnapshot], ownPID: Int32) -> Bool {
        let theirs = windows.filter { $0.pid != ownPID && $0.layer == 0 && $0.alpha > 0.01 }
        if separateSpaces { return fills(display, theirs) }
        let all = displays.isEmpty ? [display] : displays
        return all.contains { fills($0, theirs) }
    }

    private static func fills(_ d: DisplaySnapshot, _ windows: [WindowSnapshot]) -> Bool {
        let here = windows.filter { $0.axFullScreen != false && $0.bounds.intersects(d.frame) }
        let spanning = here.filter { spansHeight($0, d) }
        if spanning.contains(where: { abs($0.bounds.minX - d.frame.minX) <= tolerance && abs($0.bounds.width - d.frame.width) <= tolerance }) {
            return true
        }
        return tilesAcross(spanning.map { $0.bounds }, d)
    }

    /// From the top of the display (or, when Accessibility says full screen, the notch's strip) to its bottom.
    private static func spansHeight(_ w: WindowSnapshot, _ d: DisplaySnapshot) -> Bool {
        let slack = w.axFullScreen == true ? d.safeAreaTop : 0
        let topOK = w.bounds.minY >= d.frame.minY - tolerance && w.bounds.minY <= d.frame.minY + slack + tolerance
        return topOK && abs(w.bounds.maxY - d.frame.maxY) <= tolerance
    }

    /// Two or more full-height windows that chain across the display's width (Split View).
    private static func tilesAcross(_ rects: [CGRect], _ d: DisplaySnapshot) -> Bool {
        let tiles = rects.filter { $0.width >= d.frame.width * tooSmallToTile }.sorted { $0.minX < $1.minX }
        guard tiles.count >= 2, abs(tiles[0].minX - d.frame.minX) <= tolerance else { return false }
        var reach = tiles[0].maxX
        for tile in tiles.dropFirst() {
            guard tile.minX <= reach + dividerGap else { return false }
            reach = max(reach, tile.maxX)
        }
        return abs(reach - d.frame.maxX) <= tolerance
    }
}
