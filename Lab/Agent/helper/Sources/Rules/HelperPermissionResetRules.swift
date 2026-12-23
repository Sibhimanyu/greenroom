//
//  HelperPermissionResetRules.swift
//
//  When the helper's old privacy entry is cleared before asking again (PROTOCOL.md 6.19), and where the drag tile goes.
//  macOS ties an entry to the build it was made for: after an update it can look switched on without counting, and macOS
//  offers its prompt only once. Pure Foundation.
//
import CoreGraphics
import Foundation

enum PermissionResetRules {
    /// A second click right after a reset does not take the new entry away from under the tester.
    static let cooldown: TimeInterval = 30
    /// How long the helper waits for `permission.reset_done` before it runs `tccutil` itself.
    static let serviceWait: TimeInterval = 5

    /// `tccutil`'s name for the permission; nil for camera and microphone, which are never reset.
    static func service(_ permission: SetupPermission) -> String? {
        switch permission {
        case .screen: "ScreenCapture"
        case .accessibility: "Accessibility"
        case .inputMonitoring: "ListenEvent"
        case .camera, .microphone: nil
        }
    }

    static func arguments(_ permission: SetupPermission, bundleID: String) -> [String]? {
        service(permission).map { ["reset", $0, bundleID] }
    }

    /// Never a granted permission. `fresh` is what a new process of the helper sees: Screen Recording and Input
    /// Monitoring can be switched on while this process still says no, so without that answer nothing is reset.
    static func shouldReset(_ permission: SetupPermission, here: HelperPermissions, fresh: HelperPermissions?, lastReset: Date?, now: Date) -> Bool {
        guard service(permission) != nil, let fresh, !permission.allowed(here), !permission.allowed(fresh) else { return false }
        if let lastReset, now.timeIntervalSince(lastReset) < cooldown { return false }
        return true
    }
}

enum DragTileRules {
    static let line = "Turn on Greenroom Lab Helper in the list, or drag this icon into it."
    static let gap: CGFloat = 12
    static let showInFinder = "Show in Finder"

    /// The installed helper is in a folder Finder hides, so the + button's picker does not lead there by itself.
    static func location(of app: URL) -> String { "It is in \(app.deletingLastPathComponent().path)." }

    /// Lists that accept an app dropped into them.
    static func offered(for permission: SetupPermission) -> Bool { PermissionResetRules.service(permission) != nil }

    /// The tile's origin (AppKit coordinates): right of the Settings window, else left of it, else at the bottom centre
    /// of the screen. `settings` nil: the window is not there (yet).
    static func origin(size: CGSize, settings: CGRect?, screen: CGRect) -> CGPoint {
        let bottomCentre = CGPoint(x: (screen.midX - size.width / 2).rounded(), y: screen.minY + gap)
        guard let settings else { return bottomCentre }
        let y = min(max(settings.minY, screen.minY + gap), screen.maxY - size.height - gap)
        if settings.maxX + gap + size.width <= screen.maxX { return CGPoint(x: settings.maxX + gap, y: y) }
        if settings.minX - gap - size.width >= screen.minX { return CGPoint(x: settings.minX - gap - size.width, y: y) }
        return bottomCentre
    }

    /// Window-list rectangles count from the top of the main screen; AppKit counts from its bottom.
    static func appKitRect(fromWindowList rect: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
