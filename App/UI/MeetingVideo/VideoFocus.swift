//
//  VideoFocus.swift
//  Greenroom
//
//  Reads where the view windows stand on screen (key window, front-to-back
//  order, what covers what) and hands it to the pure rules in
//  App/Zoom/VideoFocusRules.swift. Spec: video-subscriptions R5.6.
//
import AppKit

@MainActor
enum VideoFocus {
    /// One entry per window. Geometry comes from the window server's on-screen
    /// list (front to back, no screen-recording permission needed for bounds).
    static func windows(_ controllers: [MeetingViewWindowController], tieBreak: (MeetingView) -> Int) -> [FocusWindow] {
        let infos = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        struct Item { var number: Int; var rect: CGRect; var layer: Int }
        let items: [Item] = infos.compactMap { d in
            guard let n = d[kCGWindowNumber as String] as? Int,
                  let b = d[kCGWindowBounds as String] as? [String: CGFloat],
                  let layer = d[kCGWindowLayer as String] as? Int,
                  (d[kCGWindowAlpha as String] as? Double ?? 1) > 0.05 else { return nil }
            return Item(number: n, rect: CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0), layer: layer)
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let keyNumber = NSApp.keyWindow?.windowNumber
        return controllers.map { c in
            let panel = c.panel
            var z: Int?
            var fraction = 1.0
            if let index = items.firstIndex(where: { $0.number == panel.windowNumber }) {
                let ours = Set(controllers.map(\.panel.windowNumber))
                z = items[..<index].filter { ours.contains($0.number) }.count
                let f = panel.frame
                let top = CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
                let covers = items[..<index].filter { $0.layer == 0 && $0.rect.width > 40 && $0.rect.height > 40 }.map(\.rect)
                fraction = FocusRules.visibleFraction(of: top, over: covers)
            }
            return FocusWindow(id: String(describing: c.view.rawValue), isKey: panel.windowNumber == keyNumber, zOrder: z,
                               minimised: panel.isMiniaturized || !panel.isVisible, visibleFraction: fraction,
                               tieBreak: tieBreak(c.view))
        }
    }
}
