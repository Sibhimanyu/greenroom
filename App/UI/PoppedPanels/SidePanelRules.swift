//
//  SidePanelRules.swift
//  Greenroom
//
//  Where a Meeting-window panel opens (docs/specs/side-panels.md). Pure: no AppKit.
//
//  Four panels (Chat, Participants, Studio, Notes) can each be in one of three places: the Meeting
//  window's side column (one at a time), a floating panel from the Bar, or a window of their own
//  (popped out). The Meeting window always uses the side column; the Bar always uses the floating
//  form; a panel that is popped out is brought forward, never opened twice.
//
import Foundation

/// Which panel the Meeting window's right column shows. One at a time. `.shots` is the Studio.
enum MeetingSidePanel: Equatable, Hashable, CaseIterable { case chat, people, shots, notes }

enum SidePanelRules {

    /// Who asked: the Meeting window's own toolbar and shortcuts, or the Bar.
    enum Source: Equatable { case meetingWindow, bar }

    /// What to do. One value, so no caller can leave a panel open in two places.
    enum Step: Equatable {
        case showSide(MeetingSidePanel)
        case closeSide
        case showFloating(MeetingSidePanel)
        case closeFloating(MeetingSidePanel)
        case bringForward(MeetingSidePanel)
    }

    /// Where each panel is now.
    struct Where: Equatable {
        var side: MeetingSidePanel?
        var poppedOut: Set<MeetingSidePanel> = []
        var floating: Set<MeetingSidePanel> = []
        /// What the side column showed when the Meeting window closed (R7).
        var remembered: MeetingSidePanel?
    }

    // MARK: Opening (R1, R2, R5)

    static func open(_ panel: MeetingSidePanel, from source: Source, at state: Where) -> Step {
        if state.poppedOut.contains(panel) { return .bringForward(panel) }
        switch source {
        case .meetingWindow: return .showSide(panel)
        case .bar: return .showFloating(panel)
        }
    }

    /// A button or shortcut pressed again. A popped-out panel is its own window's to close, so a press
    /// only brings it forward.
    static func toggle(_ panel: MeetingSidePanel, from source: Source, at state: Where) -> Step {
        if state.poppedOut.contains(panel) { return .bringForward(panel) }
        switch source {
        case .meetingWindow: return state.side == panel ? .closeSide : .showSide(panel)
        case .bar: return state.floating.contains(panel) ? .closeFloating(panel) : .showFloating(panel)
        }
    }

    // MARK: Pop out and back (R4, R6)

    static func popOut(_ panel: MeetingSidePanel, from state: Where) -> Where {
        guard state.side == panel else { return state }
        var out = state
        out.side = nil
        out.poppedOut.insert(panel)
        return out
    }

    /// "Back to the side": the panel takes the column, whatever was in it.
    static func docked(_ panel: MeetingSidePanel, from state: Where) -> Where {
        var out = state
        out.poppedOut.remove(panel)
        out.side = panel
        out.remembered = nil
        return out
    }

    // MARK: The Meeting window closes and opens (R7)

    static func windowClosed(from state: Where) -> Where {
        var out = state
        if let side = state.side { out.remembered = side }
        out.side = nil
        return out
    }

    static func windowReopened(from state: Where) -> Where {
        var out = state
        if out.side == nil, let back = state.remembered, !state.poppedOut.contains(back) { out.side = back }
        out.remembered = nil
        return out
    }

    // MARK: The meeting ends (R8)

    /// Notes is left to its own save: it writes the draft and then closes with the session.
    static func closesWhenMeetingEnds(_ panel: MeetingSidePanel) -> Bool { panel != .notes }

    // MARK: Notes (R10)

    /// The floating notes bar and the Notes panel are the same notes; only one is shown.
    /// R100.3: notes are open when the floating bar is wanted or they are a panel. The Meeting toolbar's Notes cell,
    /// the notes bar's cell and the menu bar all read this one rule.
    static func notesOpen(barWanted: Bool, inPanel: Bool) -> Bool { barWanted || inPanel }

    static func notesBarShows(wanted: Bool, inPanel: Bool) -> Bool { wanted && !inPanel }

    // MARK: Words (R3)

    static let popOutLabel = "Pop out"
    static let backLabel = "Back to the side"

    static func title(_ panel: MeetingSidePanel, people: Int) -> String {
        switch panel {
        case .chat: return "Chat"
        case .people: return "Participants (\(people))"
        case .shots: return "Recording"
        case .notes: return "Feedback"
        }
    }

    /// A popped-out window's title: no count, which changes under the title bar.
    static func windowTitle(_ panel: MeetingSidePanel) -> String { title(panel, people: 0).replacingOccurrences(of: " (0)", with: "") }

    // MARK: The window's size and place (R4)

    /// The column the Meeting window gives a docked panel: Studio is wider (R35.13: two monitors side by side need
    /// 400), the rest keep the standard 320.
    static func columnWidth(_ panel: MeetingSidePanel) -> CGFloat {
        panel == .shots ? RecordingPanelRules.sideColumnWidth : 320
    }

    static func defaultSize(_ panel: MeetingSidePanel) -> CGSize {
        switch panel {
        case .chat: return CGSize(width: 360, height: 520)
        case .people: return CGSize(width: 340, height: 520)
        case .shots: return CGSize(width: 400, height: 760)
        case .notes: return CGSize(width: 360, height: 420)
        }
    }

    /// Enough for each panel's content: Chat's own minimum is 300 wide, Studio's tiles need the side
    /// column's width.
    static func minSize(_ panel: MeetingSidePanel) -> CGSize {
        switch panel {
        case .chat: return CGSize(width: 300, height: 300)
        case .people: return CGSize(width: 260, height: 260)
        case .shots: return CGSize(width: 340, height: 480)
        case .notes: return CGSize(width: 280, height: 220)
        }
    }

    static func clamped(_ size: CGSize, for panel: MeetingSidePanel) -> CGSize {
        let least = minSize(panel)
        return CGSize(width: max(size.width, least.width), height: max(size.height, least.height))
    }

    /// Where a popped-out window opens. A frame it had earlier in the run wins while it is still on a
    /// screen; otherwise it sits at the Meeting window's right edge, on that window's screen, each
    /// further one offset so they do not hide each other. Always inside a screen's visible area.
    static func popOutFrame(_ panel: MeetingSidePanel, remembered: CGRect?, meeting: CGRect?,
                            areas: [CGRect], cascade: Int) -> CGRect {
        let fallback = CGRect(x: 0, y: 0, width: 1440, height: 900)
        if let remembered,
           areas.contains(where: { $0.intersection(remembered).width >= 120 && $0.intersection(remembered).height >= 60 }) {
            return remembered
        }
        let area = meeting.flatMap { m in areas.first { $0.contains(CGPoint(x: m.midX, y: m.midY)) } }
            ?? areas.first ?? fallback
        let margin: CGFloat = 12
        var size = remembered?.size ?? defaultSize(panel)
        size.width = min(size.width, max(minSize(panel).width, area.width - 2 * margin))
        size.height = min(size.height, max(minSize(panel).height, area.height - 2 * margin))
        let offset = CGFloat(cascade) * 28
        let anchor = meeting ?? area
        var origin = CGPoint(x: anchor.maxX - size.width - 24 - offset, y: anchor.maxY - size.height - 60 - offset)
        origin.x = min(max(origin.x, area.minX + margin), max(area.minX + margin, area.maxX - size.width - margin))
        origin.y = min(max(origin.y, area.minY + margin), max(area.minY + margin, area.maxY - size.height - margin))
        return CGRect(origin: origin, size: size)
    }
}
