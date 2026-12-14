//
//  MeetingViewsMenu.swift
//  Greenroom
//
//  The Views menu as data: the Meeting window, then every view, a checkmark on
//  each that is open. It lives in the toolbar's More menu and in the floating
//  bar's puck menu, so the two cannot disagree. Choosing an item opens that
//  window (at its layout rectangle if the layout has one, else where it was
//  last left) or closes it.
//
import Foundation

extension MeetingMenus {

    struct ViewsMenuState: Equatable {
        /// Greenroom's meeting window is open and showing (`MeetingSurfaces.meetingWindowTicked`, R97.3).
        var meetingWindowOpen = false
        /// The views that have a window open now.
        var openViews: Set<MeetingView> = []
        /// Views need Greenroom's own meeting UI and the kill switch on.
        var viewsAvailable = true
        /// R88.2: Greenroom's own windows. The Recording window (floating, side column or popped out) is open.
        var recordingOpen = false
        /// The Projector window is open.
        var projectorOpen = false
        /// A second display it could go on (extended, not mirrored).
        var projectorPossible = false
    }

    static let projectorNeeds = "Needs a second display"

    /// Meeting window first, a divider, then the views in their fixed order, then Greenroom's own windows (Recording,
    /// Projector) when the caller can open them. With views unavailable only the Meeting window (and Greenroom's own)
    /// are offered. R88.1: Spotlight person is retired (R51) and shows only while a saved one is open, so it can close.
    static func views(_ state: ViewsMenuState,
                      toggleMeetingWindow: @escaping () -> Void,
                      toggleView: @escaping (MeetingView) -> Void,
                      toggleRecording: (() -> Void)? = nil,
                      toggleProjector: (() -> Void)? = nil) -> [MenuEntry] {
        var out: [MenuEntry] = [
            .item("Meeting window", checked: state.meetingWindowOpen, toggleMeetingWindow),
        ]
        if state.viewsAvailable {
            out.append(.separator)
            out += MeetingView.allCases
                .filter { $0 != .spotlight || state.openViews.contains(.spotlight) }
                .map { view in .item(view.title, checked: state.openViews.contains(view)) { toggleView(view) } }
        }
        var own: [MenuEntry] = []
        if let toggleRecording {
            own.append(.item("Recording", checked: state.recordingOpen, toggleRecording))
        }
        if let toggleProjector {
            let can = state.projectorOpen || state.projectorPossible
            own.append(.item(RoomScreenRules.title, checked: state.projectorOpen, enabled: can,
                             note: can ? nil : projectorNeeds, toggleProjector))
        }
        if !own.isEmpty { out += [.separator] + own }
        return out
    }

    /// R94: the Meeting window's View menu offers the same windows as the bar, as one "Windows" submenu: the views and
    /// Greenroom's own windows, without the Meeting window itself (you are in it). Nil when there is nothing to offer.
    static func windowsSubmenu(_ views: [MenuEntry]) -> MenuEntry? {
        let rest = views.filter { $0.title != "Meeting window" }.tidiedSeparators
        return rest.isEmpty ? nil : .submenu("Windows", rest)
    }

    /// R88.3: the bar's Views menu while the Meeting window is away: the windows only, then Meeting info and the Zoom
    /// app. The bar's own cells hold the microphone, camera and sharing, so their menus are not repeated here.
    /// `pickers`: an open title-less view's own choice (whose screen a Shared screen window shows); usually none.
    static func barViews(_ views: [MenuEntry], pickers: [MenuEntry] = [], facts: MeetingFacts, _ a: MoreMenuActions) -> [MenuEntry] {
        let windows = pickers.isEmpty ? views : views + [.separator] + pickers
        return windows + [.separator] + more(overflow: [], facts: facts, views: [], a)
    }
}
