//
//  AppWindowManager.swift
//  Greenroom
//
//  Reusable Accessibility-API window positioning for ANY running app,
//  extracted from ZoomWindowManager (which now delegates here). Most apps
//  have no AppleScript dictionary (Chrome being the notable exception -
//  see ChromeWindowManager), so moving another app's windows means the raw
//  AX API, which needs the one-time grant under System Settings ->
//  Privacy & Security -> Accessibility. That grant is for GREENROOM as a
//  whole, not per target app - once given, every app's windows are
//  movable. Without it, every setter here silently does nothing.
//
import AppKit
import ApplicationServices

enum AppWindowManager {

    static var hasAccessibilityPermission: Bool { AXIsProcessTrusted() }

    /// Shows the system's "grant Accessibility" prompt (once; macOS
    /// ignores repeat calls until the user acts).
    static func promptForAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    /// Jumps straight to the Accessibility pane - the system prompt above
    /// only appears once ever, so Settings UIs need a way back in.
    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    /// All AX windows of the app, front-to-back. Empty when the app isn't
    /// running or the Accessibility grant is missing.
    static func windows(ofAppWithBundleID bundleID: String) -> [AXUIElement] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            return []
        }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else {
            return []
        }
        return windows
    }

    /// The app's focused window, falling back to the first listed one -
    /// what "the window" means for tiling a freshly launched app.
    static func frontWindow(ofAppWithBundleID bundleID: String) -> AXUIElement? {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var focusedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
               let focused = focusedRef {
                return (focused as! AXUIElement)
            }
        }
        return windows(ofAppWithBundleID: bundleID).first
    }

    /// Brings an app to the front, and with Accessibility granted raises the one
    /// window given (matched by its frame) above the app's other windows.
    /// Without the grant the app still comes forward with its own front window.
    static func bringForward(_ app: NSRunningApplication, windowID: CGWindowID?) {
        if let windowID, hasAccessibilityPermission,
           let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]])?.first,
           let bounds = info[kCGWindowBounds as String] as? NSDictionary,
           let target = CGRect(dictionaryRepresentation: bounds) {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var windowsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
               let windows = windowsRef as? [AXUIElement],
               let match = windows.first(where: { w in
                   guard let f = frame(of: w) else { return false }
                   return abs(f.minX - target.minX) < 2 && abs(f.minY - target.minY) < 2
                       && abs(f.width - target.width) < 2 && abs(f.height - target.height) < 2
               }) {
                AXUIElementSetAttributeValue(match, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(match, kAXRaiseAction as CFString)
            }
        }
        // macOS 14 lets an app hand the front over only when it offers it,
        // and only the active app can offer. Greenroom is often in the
        // background when a take starts, so the offer is refused; asking
        // Launch Services to open the app (what `open -a` does) still works.
        NSApp.yieldActivation(to: app)
        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard !app.isTerminated, !app.isActive, let url = app.bundleURL else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: url, configuration: config)
        }
    }

    /// Snap Back: the app's front window to the top, at once. With Accessibility this works while another app
    /// is active; without it the app is only asked to come forward.
    static func raiseFrontWindow(of app: NSRunningApplication) {
        guard hasAccessibilityPermission else { app.activate(); return }
        if let bundleID = app.bundleIdentifier, let window = frontWindow(ofAppWithBundleID: bundleID) {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier),
                                     kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    static func title(of window: AXUIElement) -> String? {
        var titleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef)
        return titleRef as? String
    }

    /// The window's live frame in AX (top-left-origin) coordinates.
    static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = readPosition(of: window), let size = readSize(of: window) else { return nil }
        return CGRect(origin: position, size: size)
    }

    /// Sets the window's frame (AX top-left coordinates) and returns the
    /// ACTUAL resulting frame - apps clamp resizes below their minimum
    /// window size, so what was asked for and what happened can differ,
    /// and callers laying out around the window need the truth.
    ///
    /// `pinTopRight` places the window so its top-RIGHT corner lands on
    /// the frame's top-right corner regardless of clamping (what the Zoom
    /// meeting slot wants); otherwise the origin is pinned as usual, with
    /// the size re-asserted after the move in case the window's original
    /// position didn't leave room to grow.
    @discardableResult
    static func setFrame(_ frame: CGRect, of window: AXUIElement, pinTopRight: Bool = false) -> CGRect? {
        var requestedSize = CGSize(width: frame.width, height: frame.height)
        guard let sizeValue = AXValueCreate(.cgSize, &requestedSize) else { return nil }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)

        let actualSize = readSize(of: window) ?? requestedSize
        var position = pinTopRight
            ? CGPoint(x: frame.maxX - actualSize.width, y: frame.minY)
            : frame.origin
        guard let positionValue = AXValueCreate(.cgPoint, &position) else { return nil }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)

        if !pinTopRight {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }

        let finalPosition = readPosition(of: window) ?? position
        let finalSize = readSize(of: window) ?? actualSize
        return CGRect(origin: finalPosition, size: finalSize)
    }

    static func minimize(_ window: AXUIElement) {
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
    }

    /// Polls until the app has a window (a cold-launched app takes a
    /// while to show its first one), then parks the front window in
    /// `frame` (AX top-left coordinates). Returns the window's actual
    /// resulting frame, or nil if no window appeared before the timeout.
    static func positionFrontWindow(bundleID: String, frame: CGRect, timeout: TimeInterval) async -> CGRect? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let window = frontWindow(ofAppWithBundleID: bundleID),
               let actual = setFrame(frame, of: window) {
                return actual
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return nil
    }

    /// Whether the window is in a full-screen Space (AXFullScreen). Such a window
    /// ignores a frame, so a layout leaves it alone.
    static func isFullScreen(_ window: AXUIElement) -> Bool {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &ref) == .success,
              let value = ref as? Bool else { return false }
        return value
    }

    enum PlaceOutcome {
        case placed(CGRect)   // the frame the window actually ended up with
        case fullScreen       // left alone
        case noWindow         // none appeared before the timeout
        case stale            // a newer placing run took over while this one waited: nothing was moved
    }

    /// `positionFrontWindow`, but a window in a full-screen Space is skipped
    /// rather than fought, and the result says which happened.
    /// `isCurrent` is asked before every attempt: a newer run (Snap Back, another workspace) ends this one.
    @MainActor
    static func placeFrontWindow(bundleID: String, frame: CGRect, timeout: TimeInterval,
                                 isCurrent: @MainActor () -> Bool = { true }) async -> PlaceOutcome {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            guard isCurrent() else { return .stale }
            if let window = frontWindow(ofAppWithBundleID: bundleID) {
                if isFullScreen(window) { return .fullScreen }
                if let actual = setFrame(frame, of: window) { return .placed(actual) }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return .noWindow
    }

    private static func readSize(of window: AXUIElement) -> CGSize? {
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let value = sizeRef else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    private static func readPosition(of window: AXUIElement) -> CGPoint? {
        var positionRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionRef) == .success,
              let value = positionRef else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }
}
