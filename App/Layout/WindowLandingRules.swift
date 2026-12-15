//
//  WindowLandingRules.swift
//  Greenroom
//
//  Where a workspace's windows land on a display that is showing a full-screen app (owner, 2026-12-15:
//  "It should take the empty desktop and go from there", not lie over full-screen Safari). Choosing a
//  workspace, Start and Snap Back put Greenroom's own windows on that display's ordinary desktop and bring
//  that desktop into view; the full-screen app stays full screen in its own Space. Other apps' windows
//  have no public way to pick a Space, so they wait as a pending first placement until the display shows
//  its desktop. Windows opened on demand keep coming to the desktop in view (`comeToThisDesktop`).
//
//  Pure: Foundation only. The Space calls live in one small adapter, `DesktopLanding.swift`, so how Spaces
//  really behave can be changed in one place.
//
import Foundation

/// Where one window goes.
enum WindowLanding: Equatable, CaseIterable {
    /// Place it as before: the display shows its ordinary desktop, nothing special.
    case desktop
    /// One of ours, on a display showing a full-screen app, in a pass the owner asked for: onto that
    /// display's ordinary desktop, and that desktop comes into view.
    case spaceInView
    /// One of ours, on a display showing a full-screen app, opened by something other than a placing
    /// pass the owner asked for: it comes to the desktop in view, over the app (`comeToThisDesktop`).
    case here
    /// Another app's window: a pending first placement until the display shows its desktop.
    case wait
}

enum WindowLandingRules {

    enum Owner: Equatable, CaseIterable { case ownWindow, otherApp }

    /// The landing table. `displayIsFullScreen`: the display shows a full-screen app (`FullScreenDetector`).
    static func landing(trigger: PlacementTrigger, displayIsFullScreen: Bool, owner: Owner) -> WindowLanding {
        guard displayIsFullScreen else { return .desktop }
        switch owner {
        case .otherApp: return .wait
        case .ownWindow: return LayoutPlacementRules.isExplicit(trigger) ? .spaceInView : .here
        }
    }

    /// The line the session log gets for each decision.
    static func logLine(window: String, display: String, landing: WindowLanding) -> String {
        switch landing {
        case .desktop:
            return "\(window) on \(display): the display shows its desktop, placed there."
        case .spaceInView:
            return "\(window) on \(display): a full-screen app is showing there, so the window goes to the desktop and the desktop comes into view."
        case .here:
            return "\(window) on \(display): a full-screen app is showing there, so the window opens over it, where you are."
        case .wait:
            return "\(window) on \(display): a full-screen app is showing there, so the window waits until that display shows its desktop."
        }
    }

    /// The short notice when a window was sent to the desktop but the desktop did not come into view
    /// (nil when it did, or when there was nothing to bring). `onActiveSpace`: the window is on a Space in view.
    static func notice(landing: WindowLanding, display: String, onActiveSpace: Bool) -> String? {
        guard landing == .spaceInView, !onActiveSpace else { return nil }
        return "Your windows are on the desktop of \(display). A full-screen app is showing there: switch to that desktop (Control-arrow) to see them."
    }

    /// The notice for a pending app window that is still waiting.
    static func waitingNotice(display: String) -> String {
        "Some apps will move into place when \(display) shows its desktop."
    }
}
