//
//  LabNewbieSafety.swift
//
//  Newbie on This Mac (R54): the pure rules that keep it inside the one app the person chose and that notice the
//  person's own mouse. Asked right before every action; the OS is read behind `LabNewbieDesktop`. Coordinates are
//  CoreGraphics' global ones (top left, points). Tested in Lab/Tests/LabNewbieSafetyTests.swift.
//
import CoreGraphics
import Foundation

/// An app on this Mac Newbie may be told to stay in.
struct LabNewbieApp: Codable, Hashable, Sendable {
    var name: String
    var bundleID: String?
    var pid: Int32
}

/// One window on screen, as `CGWindowListCopyWindowInfo` lists them (front to back).
struct LabDesktopWindow: Equatable {
    var number: Int
    var pid: Int32
    /// The owner's name as macOS says it, and its bundle id when it has one. Never a window title.
    var owner: String
    var bundleID: String?
    var layer: Int
    var bounds: CGRect
    var alpha: Double = 1
}

/// The display the picture is of, and the part of it the Dock does not take.
struct LabDesktopScreen: Equatable {
    var display: CGRect
    var visible: CGRect
    /// The cursor's window layer: it and what is above it let clicks through.
    var cursorLayer: Int
}

enum LabNewbieSafety {
    /// What the helper writes into `eventSourceUserData` of what it posts (`injectedMarker`, Lab/Agent/helper
    /// HelperInput.swift; a test holds the two together). Such an event is not the person's.
    static let injectedMarker: Int64 = 0x4C41_4231   // "LAB1"

    /// No click this close to the screen's edge: a hidden Dock and the hot corners answer there.
    static let edge: CGFloat = 4
    /// Where notification banners come up.
    static let banner = CGSize(width: 400, height: 200)

    static func outside(_ app: LabNewbieApp) -> String { "Not done: that is outside \(app.name)." }

    private static let notifications: Set<String> = ["com.apple.notificationcenterui", "Notification Center", "Notification Centre"]
    /// Windows that take the keyboard over an app that stays in front.
    private static let keyboardTakers: Set<String> = [
        "com.apple.Spotlight", "Spotlight", "com.apple.SecurityAgent", "SecurityAgent", "com.apple.UserNotificationCenter",
        "UserNotificationCenter", "com.apple.accessibility.universalAccessAuthWarn", "universalAccessAuthWarn", "coreauthd",
    ]

    private static func owner(_ w: LabDesktopWindow, isOne of: Set<String>) -> Bool {
        of.contains(w.owner) || w.bundleID.map(of.contains) == true
    }

    /// Why a click or scroll at `point` may not be sent, nil when it may: the front-most window there must be the
    /// chosen app's. Passed over: Lab's own floating panels (`passThrough`), the cursor, and screen-wide layers above
    /// the ordinary windows, which clicks go through (the helper's overlay, the Dock's). Any other window of Lab's is
    /// not passed over, so Newbie never clicks Lab.
    static func pointProblem(_ point: CGPoint, app: LabNewbieApp, windows: [LabDesktopWindow], screen: LabDesktopScreen,
                             passThrough: Set<Int>) -> String? {
        let refused = outside(app), display = screen.display
        guard display.insetBy(dx: edge, dy: edge).contains(point) else { return refused }
        if point.x > display.maxX - banner.width, point.y < display.minY + banner.height,
           windows.contains(where: { $0.layer > 0 && $0.alpha > 0 && owner($0, isOne: notifications) && $0.bounds.contains(point) }) {
            return refused
        }
        for w in windows where w.alpha > 0 && w.bounds.contains(point) {
            if passThrough.contains(w.number) || w.layer >= screen.cursorLayer { continue }
            if w.layer > 0 && w.bounds.contains(display) { continue }
            guard w.pid == app.pid else { return refused }
            // The Dock's strip: a window reaching under it does not make a click there the app's, unless the app
            // fills the screen and the Dock is away.
            let fills = w.bounds.width >= display.width && w.bounds.maxY >= display.maxY && w.bounds.minY <= display.minY + 80
            let inDock = point.x < screen.visible.minX || point.x >= screen.visible.maxX || point.y >= screen.visible.maxY
            return inDock && !fills ? refused : nil
        }
        return refused
    }

    /// Why keys may not be sent, nil when they may.
    static func keyboardProblem(app: LabNewbieApp, front: Int32?, windows: [LabDesktopWindow], screen: LabDesktopScreen) -> String? {
        if front != app.pid { return "Not done: \(app.name) is not in front." }
        let taken = windows.contains {
            $0.layer >= 0 && $0.alpha > 0 && !$0.bounds.contains(screen.display) && $0.bounds.width > 40 && $0.bounds.height > 40
                && owner($0, isOne: keyboardTakers)
        }
        return taken ? "Not done: a window from macOS is open." : nil
    }

    /// Keys that leave the app: switching, Spotlight, quitting, hiding, logging out, Force Quit, Mission Control, the
    /// Dock and menu bar keys, screenshots, and the Help search that reaches the menu bar.
    static func leavesApp(_ stroke: LabKeyStroke) -> Bool {
        let name = stroke.name.lowercased(), mods = Set(stroke.modifiers)
        let command = mods.contains("command"), control = mods.contains("control")
        if ["f3", "f4", "f11"].contains(name) { return true }
        if command && ["tab", "space", "q", "h"].contains(name) { return true }
        if command && mods.contains("alt") && ["escape", "d"].contains(name) { return true }
        if command && mods.contains("shift") && ["3", "4", "5", "6", "/", "?"].contains(name) { return true }
        if control && (["space", "arrowup", "arrowdown", "arrowleft", "arrowright"].contains(name)
                       || (name.count > 1 && name.hasPrefix("f") && Int(name.dropFirst()) != nil)) { return true }
        return false
    }

    /// The clipboard is the person's: a password may be on it.
    static func pastes(_ stroke: LabKeyStroke) -> Bool {
        let mods = Set(stroke.modifiers)
        return stroke.name.lowercased() == "v" && (mods.contains("command") || mods.contains("control"))
    }
    static let pasteWords = "Not done: Newbie does not use this Mac\u{2019}s clipboard."

    /// Apps it is never offered: a shell, the person's files, this Mac's settings, their passwords.
    static let neverOffered: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "org.alacritty", "com.github.wez.wezterm", "com.apple.finder", "com.apple.systempreferences", "com.apple.keychainaccess",
        "com.apple.Passwords", "com.apple.ActivityMonitor", "com.apple.DiskUtility", "com.apple.ScriptEditor2", "com.apple.Automator",
        "com.1password.1password", "com.bitwarden.desktop",
    ]
    static func mayOffer(_ bundleID: String?) -> Bool { bundleID.map { !neverOffered.contains($0) } ?? true }

    static func leavesWords(_ app: LabNewbieApp) -> String { "Not done: that key would leave \(app.name)." }
}

/// The person's own hand on this Mac.
struct LabPersonInput: Equatable {
    enum Kind { case move, click, scroll }
    var kind: Kind
    var location: CGPoint
    /// The event's `eventSourceUserData`.
    var marker: Int64 = 0
    var ms: Int
}

/// Whether what the mouse did means the person wants it back. A click or a scroll at once; moving only past a
/// threshold, so a bump does not count. What Newbie sent, and what happens on its own card, never counts.
struct LabNewbieNudge {
    static let threshold: CGFloat = 12
    /// A rest this long starts the distance again.
    static let restMs = 800
    /// Just after Start and Resume the hand is still on the mouse: moves do not count yet (clicks do).
    static let graceMs = 1500

    private var anchor: CGPoint?
    private var lastMs = 0
    private let armedMs: Int

    init(armedMs: Int) { self.armedMs = armedMs }

    mutating func steppedIn(_ e: LabPersonInput, card: CGRect) -> Bool {
        if e.marker == LabNewbieSafety.injectedMarker {
            anchor = nil   // the pointer jumped: what was measured from is gone
            return false
        }
        if card.contains(e.location) { anchor = nil; return false }
        guard e.kind == .move else { return true }
        if anchor == nil || e.ms - lastMs > Self.restMs { anchor = e.location }
        lastMs = e.ms
        if e.ms - armedMs < Self.graceMs { anchor = e.location; return false }
        guard let anchor else { return false }
        return hypot(e.location.x - anchor.x, e.location.y - anchor.y) > Self.threshold
    }
}
