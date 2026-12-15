//
//  DesktopLanding.swift
//  Greenroom
//
//  The ONE place that talks to Spaces (owner, 2026-12-15: a workspace takes the empty desktop, it does not lie
//  over a full-screen app). How Spaces really behave can only be confirmed by trying it on a Mac with a
//  full-screen app, so everything that depends on that is here and nowhere else: if a call does not do what
//  was hoped, change this file. The decisions are pure (`WindowLandingRules`, `FullScreenDetector`).
//
//  Public APIs only: CGWindowListCopyWindowInfo to see what a display shows, AXFullScreen to confirm it when
//  Accessibility is granted, and window ordering to bring our own desktop into view. No private SkyLight or
//  CGS calls, and the full-screen app is never taken out of full screen.
//
import AppKit
import ApplicationServices

@MainActor
enum DesktopLanding {

    // MARK: Does this display show a full-screen app?

    static func displayIsFullScreen(_ screen: NSScreen) -> Bool {
        guard let mine = snapshot(of: screen) else { return false }
        let displays = NSScreen.screens.compactMap(snapshot(of:))
        let windows = windowSnapshots(candidatesFor: displays)
        return FullScreenDetector.isShowingFullScreenApp(
            mine, among: displays, separateSpaces: NSScreen.screensHaveSeparateSpaces,
            windows: windows, ownPID: ProcessInfo.processInfo.processIdentifier)
    }

    private static func snapshot(of screen: NSScreen) -> DisplaySnapshot? {
        guard let id = DisplayResolver.displayID(of: screen) else { return nil }
        return DisplaySnapshot(frame: CGDisplayBounds(id), safeAreaTop: screen.safeAreaInsets.top)
    }

    /// The on-screen window list as plain values; for a window big enough to be a candidate, Accessibility's
    /// word on AXFullScreen is added when the grant is there.
    private static func windowSnapshots(candidatesFor displays: [DisplaySnapshot]) -> [WindowSnapshot] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let trusted = AXIsProcessTrusted()
        return list.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let boundsRef = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsRef) else { return nil }
            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1
            var snap = WindowSnapshot(pid: pid, layer: layer, bounds: bounds, alpha: alpha)
            let big = displays.contains { bounds.width >= $0.frame.width * 0.2 && bounds.height >= $0.frame.height - $0.safeAreaTop - 60 }
            if trusted, layer == 0, big { snap.axFullScreen = axFullScreen(pid: pid, matching: bounds) }
            return snap
        }
    }

    /// AXFullScreen of the app's window whose frame is `bounds`; nil when it cannot be read.
    private static func axFullScreen(pid: Int32, matching bounds: CGRect) -> Bool? {
        let app = AXUIElementCreateApplication(pid)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref) == .success,
              let windows = ref as? [AXUIElement] else { return nil }
        for window in windows {
            guard let frame = frame(of: window), abs(frame.minX - bounds.minX) <= 3, abs(frame.minY - bounds.minY) <= 3,
                  abs(frame.width - bounds.width) <= 3, abs(frame.height - bounds.height) <= 3 else { continue }
            return AppWindowManager.isFullScreen(window)
        }
        return nil
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &point), AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    // MARK: Our own window onto the ordinary desktop

    /// `.spaceInView`: order the window out, make it an ordinary desktop window that never joins a full-screen
    /// Space, set its frame, order it front and bring Greenroom's desktop into view. Any other landing leaves
    /// the window to the caller. After a moment it checks the desktop did come into view; the notice goes
    /// to `log` when it did not.
    static func land(_ window: NSWindow, at frame: NSRect, landing: WindowLanding, display: String, log: @escaping (String) -> Void) {
        guard landing == .spaceInView else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderOut(nil)
        window.collectionBehavior = [.managed, .fullScreenNone]
        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak window] in
            guard let window, let line = WindowLandingRules.notice(landing: landing, display: display,
                                                                   onActiveSpace: window.isOnActiveSpace) else { return }
            log(line)
        }
    }

    // MARK: Waiting for a display's desktop

    /// Posted when the visible Space changes: a pending first placement tries again.
    static let desktopChanged = NSWorkspace.activeSpaceDidChangeNotification
}
