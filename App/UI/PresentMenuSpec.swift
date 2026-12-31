//
//  PresentMenuSpec.swift
//  Greenroom
//
//  The Present menu as data: what the class sees (the whole screen,
//  one window, the whiteboard; or Stop sharing for just you) and how you look over it. The same list opens from the floating control bar's Share
//  cell, the meeting window's Share button and the menu bar, so a person in a
//  live class can change any of it without going back to Home.
//
//  Plain values in, `[MenuEntry]` out, so a test can check every tick and every
//  greyed line. The live wiring (coordinator in, coordinator out) is in
//  PresentMenuLive.swift.
//
import Foundation

enum PresentMenu {

    /// Mirrors `ShareTarget.Kind`: the raw values are the same, so the live
    /// wiring converts by raw value.
    enum Kind: String, Equatable {
        case display, app, window, whiteboard, nothing
    }

    struct Choice: Equatable {
        var id: String
        var title: String
    }

    struct WindowChoice: Equatable {
        var bundleID: String
        var appName: String
        var title: String
        /// "App \u{2013} Title", with where it is (full screen elsewhere) after it.
        var label: String
    }

    struct State: Equatable {
        var kind: Kind = .display
        /// "" is Automatic: the main display.
        var displayID = ""
        var displays: [Choice] = []
        var windows: [WindowChoice] = []
        var windowBundleID = ""
        var windowTitle = ""
        /// R90.7: a share is chosen but Zoom ended it, so nothing is shared: no tick, and "Share again" instead of Stop.
        var zoomEndedIt = false
        /// R102: how the screen reaches the meeting (As a share / In my video); nil where it does not apply (Record mode).
        var delivery: ShareDelivery? = nil
    }

    struct Actions {
        var pickKind: (Kind) -> Void = { _ in }
        /// Stop sharing (false) or Share again (true): off remembers what was shared (R18.2).
        var setShared: (Bool) -> Void = { _ in }
        var pickDisplay: (String) -> Void = { _ in }
        var pickWindow: (WindowChoice) -> Void = { _ in }
        var pickDelivery: (ShareDelivery) -> Void = { _ in }
    }

    static let stopSharingTitle = "Stop sharing"
    static let shareAgainTitle = "Share again"
    /// R145: the meeting does not get the screen, but this Mac still captures it for the recording.
    static let stopCapturingTitle = "Stop recording my screen"

    static func entries(_ s: State, _ a: Actions) -> [MenuEntry] {
        var out: [MenuEntry] = [.header("What everyone sees")]

        // Whole screen: a submenu of displays only when there is a choice to make.
        let onScreen = s.kind == .display && !s.zoomEndedIt
        if s.displays.count > 1 {
            var kids: [MenuEntry] = [
                .item("Automatic (main display)", checked: onScreen && s.displayID.isEmpty) { a.pickDisplay("") },
            ]
            kids += s.displays.map { d in
                .item(d.title, checked: onScreen && s.displayID == d.id) { a.pickDisplay(d.id) }
            }
            out.append(.submenu("Whole screen", checked: onScreen, kids))
        } else {
            out.append(.item("Whole screen", checked: onScreen) { a.pickKind(.display) })
        }

        // One window.
        let windows: [MenuEntry] = s.windows.isEmpty
            ? [.item("No window to share", enabled: false) {}]
            : s.windows.map { w in
                .item(w.label, checked: !s.zoomEndedIt && s.kind == .window && s.windowBundleID == w.bundleID
                        && s.windowTitle == w.title) { a.pickWindow(w) }
            }
        out.append(.submenu("One window", checked: s.kind == .window && !s.zoomEndedIt, windows))

        out.append(.item("Whiteboard", checked: s.kind == .whiteboard && !s.zoomEndedIt) { a.pickKind(.whiteboard) })
        // Share off is just me (R18.4): one row for the off state, no "Just my camera" choice.
        if s.kind == .nothing || s.zoomEndedIt {
            out.append(.item(shareAgainTitle) { a.setShared(true) })
            // R145: Zoom ended or refused the share; without this row nothing could turn the screen off.
            if s.kind != .nothing { out.append(.item(stopCapturingTitle) { a.setShared(false) }) }
        } else {
            // R30.10: always allowed. With the camera off the recording shows a card and Zoom shows your name.
            out.append(.item(stopSharingTitle) { a.setShared(false) })
        }

        // R102: the Share pop-out's "How everyone sees it" (R69.2), here too, so it can change mid-meeting (R69.4).
        // `delivery` is nil unless `ShareDeliveryRules.menuOffers` (R147: all through a meeting, also before you share).
        if let current = s.delivery {
            out.append(.separator)
            out.append(.header(ShareDeliveryRules.rowTitle))
            for d in ShareDelivery.allCases {
                out.append(.item(d.title, checked: d == current, note: d.detail) { a.pickDelivery(d) })
            }
        }

        // R30.7: no Layout submenu. Layout is chosen on Home, and a pick here silently changed the share.
        return out
    }
}
