//
//  MeetingCollapseRules.swift
//  Greenroom
//
//  Small rules around the meeting surfaces: what the views a layout places
//  draw, when the pop-out chat folds, and the "Show on my share" rule (which
//  of our own windows are let into a display share). The window <-> Bar flow
//  (sizes, moves, the neighbour's room) moved into `MeetingSurface` (R76).
//  Foundation only, so the test target compiles this file as it is.
//
import Foundation

// MARK: - What a meeting surface draws besides its content

/// A meeting surface either carries its own controls or shows its content and
/// nothing else.
enum MeetingSurfaceChrome: Equatable {
    case full
    case contentOnly
    var showsControls: Bool { self == .full }
}

/// What the content views a layout places draw (owner, 2026-11-17). The main
/// Meeting window always carries its own controls; which surface is up is
/// `MeetingSurface`'s call (App/Meeting/MeetingSurface.swift). With a layout the
/// content views (Active speaker, gallery, Chat...) show content only, the
/// controls being on the window or the bar; without one the views keep theirs.
struct MeetingSurfacePlan: Equatable {
    var viewsChrome: MeetingSurfaceChrome

    static func decide(layoutActive: Bool) -> MeetingSurfacePlan {
        MeetingSurfacePlan(viewsChrome: layoutActive ? .contentOnly : .full)
    }
}

// MARK: - One control surface at a time

/// Small rules around the two surfaces. Which one shows, and the "exactly one,
/// never none" rule, are `MeetingSurface` (App/Meeting/MeetingSurface.swift).
enum MeetingSurfaces {
    /// The Meeting window is up on another desktop: open there, not shrunk or
    /// minimised. Then Expand, Chat, People and the island's waiting notice bring
    /// it to the desktop the teacher is on, full-screen apps included, without
    /// switching desktops (owner, 2026-11-16: "They should open where I am").
    static func meetingWindowElsewhere(visible: Bool, miniaturized: Bool, onActiveSpace: Bool) -> Bool {
        visible && !miniaturized && !onActiveSpace
    }

    /// R97.3: the Views menu ticks "Meeting window" for what is on screen. Open but not showing (collapsed to the bar,
    /// minimised, covered) is not ticked: the bar's menu is up for exactly that state, and choosing the item brings
    /// the window up (`toggleMeetingWindow` decides on showing, so the tick and the action now read one fact).
    static func meetingWindowTicked(open: Bool, showing: Bool) -> Bool { open && showing }

    /// The chat lives in one place at a time. The pop-out is for while the bar
    /// carries the controls; once the Meeting window is in view again it folds
    /// into the window's Chat panel. A layout's chat is a placed piece of its
    /// own and is left alone.
    static func foldsPopOutChat(windowShowing: Bool, popOutOpen: Bool, arranged: Bool) -> Bool {
        windowShowing && popOutOpen && !arranged
    }
}

// MARK: - Show on my share

/// "Show on my share": a window of ours that is let into the picture of a
/// shared display. Greenroom leaves all its own windows out of a display
/// share; this is the one way to put one back.
enum ShowOnShare {
    /// What is being shared, as far as this rule cares.
    enum ShareKind: Equatable {
        case display, app, window
        /// A whiteboard, nothing, or no share: there is no display to be on.
        case other
    }

    /// R114.3: what is actually captured. A chosen app or window that is not there falls back to the whole display
    /// (`ShareTarget.resolve`), and then the eyes must describe the display, not the old choice.
    static func capturedKind(chosen: ShareKind, fellBackToDisplay: Bool) -> ShareKind {
        fellBackToDisplay && (chosen == .app || chosen == .window) ? .display : chosen
    }

    static let label = "Show on my share"
    static let unavailableTip = "Works when you share a whole display"

    /// The windows to let through, as window numbers; nil when the switch cannot
    /// work (an app or window share captures only that app or window).
    /// `alwaysShared`: windows that are in the picture with no switch (the
    /// Greenroom Browser, ShareVisibilityRules.alwaysShared).
    /// Derived from `Visibility.windowBadge`, the one rule the canvas badges read too.
    static func exceptionIDs(kind: ShareKind, registry: Set<Int>, alwaysShared: Set<Int> = []) -> Set<Int>? {
        guard kind == .display else { return nil }
        // `registry` is the windows already marked on (the owner's per-window choice, which the
        // rule answers with `marked`); the always-shared ones come from the rule.
        let always = Visibility.windowBadge(.browser, marked: false, target: .wholeScreen).isOn ? alwaysShared : []
        return registry.union(always)
    }

    static func isAvailable(_ kind: ShareKind) -> Bool { kind == .display }

    /// The switch's tooltip and accessibility help.
    static func help(kind: ShareKind, on: Bool) -> String {
        guard isAvailable(kind) else { return unavailableTip }
        return on ? "\(ShareVisibility.classSees.label): this window is in the picture others see."
                  : "\(ShareVisibility.onlyYou.label): Greenroom\u{2019}s windows stay out of the picture."
    }

    /// Whether the window is really going out on the share.
    static func marksWindow(on: Bool, kind: ShareKind) -> Bool { on && isAvailable(kind) }
}
