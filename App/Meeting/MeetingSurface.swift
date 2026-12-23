//
//  MeetingSurface.swift
//  Greenroom
//
//  Which control surface a live meeting shows: the Meeting window or the Bar
//  (the floating control bar). One value, events in, answers out, like
//  `SessionPhase`. Spec: docs/specs/meeting-surface.md.
//
//  The rule it keeps (owner D3): while a meeting is live there is always a
//  surface, the window when nothing holds it down, else the Bar. Zero is not
//  representable: `surface` is non-nil whenever the phase is live, and `visible`
//  always contains it. Both surfaces are visible together only during a settle
//  (the 0.5 s after a cover or desktop change) or a morph (shrink/expand).
//
//  Pure value type: Foundation only, no AppKit, SwiftUI or Zoom.
//
import Foundation

struct MeetingSurface: Hashable {

    /// One of the two places the controls live.
    enum Surface: Hashable { case window, bar }

    /// What happened, in the words of the controllers.
    enum Event: Hashable, CaseIterable {
        // Lifecycle
        case startBegan
        /// Live on the Bar (the default) or on the Meeting window (the layout places one).
        case wentLiveOnBar, wentLiveOnWindow
        case sessionEnded
        // The person's choices
        case collapse, expand, toggle
        /// The person asked for the Bar (Smaller, More > Shrink, Command-M, the collapse shortcut). Taken whatever
        /// the share is, like `windowClosedByPerson` (studio-recording R30.2): a button must not do nothing.
        case collapseByPerson
        // The close button (answers are the close sheet's buttons)
        case closeRequested
        case closeEnd, closeLeave, closeShrink, closeCancel
        /// The window went away with no question (code closed it).
        case windowClosedByCode
        /// The person closed the window (the red light, Command-W, or Shrink in the close sheet).
        /// Taken whatever the share is (R18.9): a live meeting always has a surface.
        case windowClosedByPerson
        // Where the window is
        case covered, uncovered
        case movedToOtherDesktop, backOnDesktop
        case minimised, restored
        /// The speaker tile's hide / show.
        case tileHidden, tileShown
        // Bookkeeping
        /// A Dock click or menu choice. Changes nothing; read `reopenTarget`.
        case reopen
        case morphFinished
        /// The 0.5 s settle ran out.
        case settleElapsed
        /// The Meeting window was reported to exist (R56). Until then a window the model wants is opening, not gone.
        case windowAppeared
        /// The window the model wanted never appeared (R56): the Bar stands in. The only timer left, one shot.
        case windowOpenTimedOut
    }

    /// What the Meeting window says about itself, as one value (R56).
    struct WindowFacts: Hashable {
        var exists = false
        var minimised = false
        var elsewhere = false
        var covered = false
        static let missing = WindowFacts()
        static let showing = WindowFacts(exists: true)
    }

    private enum Phase: Hashable { case idle, starting, live }

    private var phase = Phase.idle
    /// The person (or a code close, or a start on the Bar) put the window away.
    private var collapsed = false
    /// The window was closed by code (or never opened): the Bar stands in, but it is
    /// not the person's choice, so a reopen brings the window back.
    private var closedByCode = false
    private(set) var isCovered = false
    private(set) var onOtherDesktop = false
    private(set) var isMinimised = false
    private var hiddenByTile = false
    private var morphing = false
    private var settling = false
    private var askingToClose = false
    /// The window has been reported to exist since the model last wanted it (R56). A wanted window not yet
    /// seen is opening, not closed: no flash of the Bar while it opens.
    private var windowSeen = false
    /// The surface that was settled on screen before the pending change.
    private var from: Surface?

    init() {}

    /// Where a meeting goes live (owner, 2026-11-26): the Bar, unless the active
    /// layout places a Meeting window piece. Leave my windows alone has none, so it
    /// starts on the Bar. Nobody joining changes it; the Bar's Meeting button and
    /// the shortcut (`expand`) bring the window up on demand.
    static func wentLive(layoutPlacesMeeting: Bool) -> Event {
        layoutPlacesMeeting ? .wentLiveOnWindow : .wentLiveOnBar
    }

    /// R11.2 (docs/specs/studio-recording.md): while the share is Nothing the live
    /// surface is the Meeting window, whatever the layout says.
    static func wentLive(layoutPlacesMeeting: Bool, sharesNothing: Bool) -> Event {
        wentLive(layoutPlacesMeeting: layoutPlacesMeeting || sharesNothing)
    }

    /// R11.2: the surface to show given the model's answer; never the Bar while
    /// the share is Nothing. Nil stays nil (not live).
    static func resolvedSurface(_ answer: Surface?, sharesNothing: Bool) -> Surface? {
        guard let answer else { return nil }
        return sharesNothing ? .window : answer
    }

    /// R11.2: nothing sends the live surface down to the Bar while the share is Nothing. The person's own
    /// close (`windowClosedByPerson`, `closeShrink`) is not "nothing": R18.9 always lands it on the Bar.
    static func mayCollapse(sharesNothing: Bool) -> Bool { !sharesNothing }

    /// R11.2: the Meeting window is wanted from the first moment live: the layout places one, or the
    /// share is Nothing (so the follow loop opens it and nothing sends it to the Bar meanwhile).
    static func windowWantedAtStart(layoutPlacesMeeting: Bool, sharesNothing: Bool) -> Bool {
        layoutPlacesMeeting || sharesNothing
    }

    // MARK: Answers

    /// Nothing holds the window down.
    var windowIsUp: Bool {
        !collapsed && !isCovered && !onOtherDesktop && !isMinimised && !hiddenByTile
    }

    /// The person is using the Meeting window, in sight or not: a window that is only covered or on another
    /// desktop still counts. What moves other windows about (the Recording panel's host) reads this, so
    /// putting a window over the meeting rearranges nothing (layouts-builder R45.9).
    var windowInUse: Bool { phase == .live && !collapsed && !hiddenByTile && !isMinimised }

    /// The surface that should carry the controls. Nil only when not live or starting.
    var surface: Surface? {
        switch phase {
        case .idle: return nil
        case .starting: return .bar
        case .live: return windowIsUp ? .window : .bar
        }
    }

    /// What may be on screen right now: the answer alone, or, during a settle or
    /// a morph, the old and the new.
    var visible: Set<Surface> {
        guard let now = surface else { return [] }
        if (morphing || settling), let old = from { return [old, now] }
        return [now]
    }

    /// The model wants the window and it has not reported itself yet.
    var windowOpening: Bool { phase == .live && surface == .window && !windowSeen }

    /// R56. What a report of the window's own state means, as events. Only a live meeting listens: nothing during
    /// starting, ending or idle (the window is opening or going away then, and says nothing true about the person's
    /// choices). A window not yet seen is opening; once seen, missing means gone.
    func events(for facts: WindowFacts) -> [Event] {
        guard phase == .live else { return [] }
        guard facts.exists else { return surface == .window && windowSeen ? [.windowClosedByCode] : [] }
        var out: [Event] = []
        if !windowSeen { out.append(.windowAppeared) }
        if facts.minimised != isMinimised { out.append(facts.minimised ? .minimised : .restored) }
        if facts.elsewhere != onOtherDesktop { out.append(facts.elsewhere ? .movedToOtherDesktop : .backOnDesktop) }
        if facts.covered != isCovered { out.append(facts.covered ? .covered : .uncovered) }
        return out
    }

    /// The meeting is live (past starting).
    var isLive: Bool { phase == .live }
    var isMorphing: Bool { morphing }
    var isSettling: Bool { settling }
    var closePromptUp: Bool { askingToClose }

    /// What a Dock click or menu choice brings forward. The window, unless the
    /// person chose the Bar (collapse, close then shrink, toggle, the speaker
    /// tile, or a start on the Bar): a window that is only covered, on
    /// another desktop or minimised comes forward. Nil only when not live or starting.
    var reopenTarget: Surface? {
        switch phase {
        case .idle: return nil
        case .starting: return .bar
        case .live: return ((collapsed && !closedByCode) || hiddenByTile) ? .bar : .window
        }
    }

    /// A layout pass (placing, re-placing) may bring the window forward. Not over a Bar
    /// the person chose: the pass only updates the frame the window will use next time.
    var layoutMayRaiseWindow: Bool { reopenTarget != .bar || phase == .starting }

    /// Does the screen agree with the model? Live: something is up and all of it
    /// is allowed. Not live: nothing is up.
    func screenMatches(_ onScreen: Set<Surface>) -> Bool {
        surface == nil ? onScreen.isEmpty : (!onScreen.isEmpty && onScreen.isSubset(of: visible))
    }

    // MARK: Events

    /// `sharesNothing` (R11.2): while the share is Nothing the window is the surface, so nothing that
    /// would put it away is taken: a code close, the speaker tile's hide, a minimise (which just
    /// minimises the window, no Bar), a collapse, the close sheet's shrink. Going live lands on the window.
    mutating func apply(_ event: Event, sharesNothing: Bool = false) {
        if event == .sessionEnded || event == .closeEnd || event == .closeLeave {
            self = MeetingSurface()
            return
        }
        if event == .startBegan {
            self = MeetingSurface()
            phase = .starting
            from = .bar
            return
        }
        guard phase != .idle else { return }

        if !Self.mayCollapse(sharesNothing: sharesNothing) {
            switch event {
            case .collapse, .windowClosedByCode, .tileHidden, .minimised: return
            case .toggle where windowIsUp: return
            default: break
            }
        }

        let before = surface
        var kind = Change.immediate

        switch event {
        case .wentLiveOnBar, .wentLiveOnWindow:
            guard phase == .starting else { return }
            phase = .live
            collapsed = event == .wentLiveOnBar && Self.mayCollapse(sharesNothing: sharesNothing)
            closedByCode = false
            kind = .morph
        case .collapse, .collapseByPerson:
            guard phase == .live else { return }
            collapsed = true
            closedByCode = false
            kind = .morph
        case .expand:
            guard phase == .live else { return }
            expandAll()
            kind = .morph
        case .toggle:
            guard phase == .live else { return }
            if windowIsUp { collapsed = true; closedByCode = false } else { expandAll() }
            kind = .morph
        case .closeRequested:
            guard phase == .live else { return }
            askingToClose = true
            return
        case .closeCancel:
            askingToClose = false
            return
        case .closeShrink:
            askingToClose = false
            guard phase == .live else { return }
            collapsed = true
            closedByCode = false
            kind = .morph
        case .windowClosedByCode, .windowClosedByPerson:
            collapsed = true
            closedByCode = true
        case .covered: isCovered = true; kind = .settle
        case .uncovered: isCovered = false; kind = .settle
        case .movedToOtherDesktop: onOtherDesktop = true; kind = .settle
        case .backOnDesktop: onOtherDesktop = false; kind = .settle
        case .minimised: isMinimised = true; kind = .morph
        case .restored: isMinimised = false; kind = .morph
        case .tileHidden: hiddenByTile = true
        case .tileShown: hiddenByTile = false
        case .reopen:
            // Brought forward: whatever only covered it is cleared. A chosen Bar stays.
            guard phase == .live, reopenTarget == .window else { return }
            collapsed = false; closedByCode = false
            isCovered = false; onOtherDesktop = false; isMinimised = false
        case .morphFinished:
            morphing = false
            if !settling { from = surface }
            return
        case .settleElapsed:
            settling = false
            if !morphing { from = surface }
            return
        case .windowAppeared:
            windowSeen = true
            return
        case .windowOpenTimedOut:
            guard windowOpening else { return }
            collapsed = true
            closedByCode = true
        case .sessionEnded, .closeEnd, .closeLeave, .startBegan:
            return
        }
        if surface == .window, before != .window { windowSeen = false }

        let changed = surface != before
        switch kind {
        case .immediate:
            if !morphing && !settling { from = surface }
        case .morph:
            if changed { morphing = true }
            if !morphing && !settling { from = surface }
        case .settle:
            if changed && phase == .live { settling = true }
            if !morphing && !settling { from = surface }
        }
    }

    private enum Change { case immediate, morph, settle }

    /// Expand brings the window to where the person is and in front.
    private mutating func expandAll() {
        collapsed = false
        closedByCode = false
        isMinimised = false
        hiddenByTile = false
        onOtherDesktop = false
        isCovered = false
    }
}

// MARK: - The flow: window <-> Bar (studio-recording R76)

/// How much of the meeting is on screen.
enum MeetingSize: String, Equatable {
    case window, bar
}

/// The one flow between the Meeting window and the Bar. The coordinator reads the world into one `Facts`
/// snapshot, asks for a plan, and performs it: it decides nothing itself (not the person-vs-code guard,
/// not whether the neighbour window takes the room, not whether the speaker tile hides).
/// Spec: docs/specs/meeting-surface.md R15 to R21; docs/specs/studio-recording.md R76.
extension MeetingSurface {

    /// Everything the flow needs to know, read once by the caller (the owner reads the screen, the
    /// coordinator the session). No static flag is read below this line.
    struct Facts: Equatable {
        // On screen (`MeetingSurfaceOwner.screenFacts()`)
        /// A morph's heading (0 the Bar, 1 the window), nil when none runs.
        var morphHeading: CGFloat?
        var windowOpen = false
        var live = false
        /// The model's reopen target is the window (a window only covered still counts).
        var reopenIsWindow = false
        var windowHidden = false
        /// Live: the window carries the controls now. False while it is covered or away and the Bar stands in.
        var windowInSight = true
        var barInstalled = false
        /// The layout places the Meeting piece at full size (not a whole display, not compact).
        var placedFull = false
        /// The layout places the Meeting piece compact: it is already small.
        var meetingIsSlot = false
        // The session (the coordinator)
        var arranged = false
        var sharesNothing = false
        var inMeeting = false
        var placesMeeting = false
        var viewWindowsOpen = false

        var morphing: Bool { morphHeading != nil }

        /// Which size the meeting is at now. First match wins: a morph's heading; no open window (the
        /// Bar); live, the model's reopen target (a window only covered is still the Window); else
        /// hidden or not.
        var size: MeetingSize {
            if let heading = morphHeading { return heading == 1 ? .window : .bar }
            guard windowOpen else { return .bar }
            if live { return reopenIsWindow ? .window : .bar }
            return windowHidden ? .bar : .window
        }

        /// Whether a Dock click, Show Greenroom or the menu bar's live header finds the meeting shrunk.
        /// Ignores morphs and whether a window is open.
        var shrunkForReopen: Bool { live ? !reopenIsWindow : windowHidden }
    }

    /// What a move does; the coordinator carries it out.
    enum Move: Equatable { case stay, collapse, expand }

    /// The answer to "go to this size": what to do, which event to tell the model, and whether a placed
    /// full-size Meeting leaves its slot, so the neighbour takes the room and the speaker tile counts as
    /// hidden (the same as hiding the speaker tile). The coordinator still needs a template to act on it.
    struct MovePlan: Equatable {
        var move: Move
        var event: Event?
        var neighbourTakesRoom = false
        static let stay = MovePlan(move: .stay, event: nil)
    }

    /// Goes to `wanted` from where the meeting is. `byPerson`: Smaller, More > Shrink, Command-M, the collapse
    /// shortcut and the close sheet's answer are the person's own ask. R11.2: sharing Nothing never goes
    /// down to the Bar by code; the person's own ask goes (R18.9, R30.2). R16: where the Bar cannot be
    /// built, the meeting stays as it is.
    static func movePlan(to wanted: MeetingSize, byPerson: Bool = false, facts: Facts) -> MovePlan {
        if wanted == .bar, !byPerson, !mayCollapse(sharesNothing: facts.sharesNothing) { return .stay }
        let from = facts.size
        let target = (wanted == .bar && !facts.barInstalled) ? from : wanted
        switch (from, target) {
        case (.window, .bar):
            let neighbour = facts.placedFull && !facts.meetingIsSlot && facts.arranged
            return MovePlan(move: .collapse, event: byPerson ? .collapseByPerson : .collapse, neighbourTakesRoom: neighbour)
        case (.bar, .window):
            return MovePlan(move: .expand, event: .expand)
        default:
            return .stay
        }
    }

    enum ExpandPlan: Equatable { case turnRound, openWindow, step }

    /// The Bar's Meeting button. A morph under way is turned round; a Bar that shows only because the
    /// window is covered brings the window up; else one step up.
    static func expandPlan(facts: Facts) -> ExpandPlan {
        if facts.morphing { return .turnRound }
        return facts.size == .bar ? .step : .openWindow
    }

    enum ToggleAction: Equatable { case expandFromBar, shrinkToBar, collapse }

    /// The shortcut and the one click. During a morph, the other way round (any heading but 0
    /// shrinks); else the window goes down and the Bar comes up.
    static func togglePlan(facts: Facts) -> ToggleAction {
        if let heading = facts.morphHeading { return heading == 0 ? .expandFromBar : .shrinkToBar }
        // The Bar is what the person sees while the window is covered: the one click brings the window up.
        return facts.size == .window && facts.windowInSight ? .collapse : .expandFromBar
    }

    /// The close button. The window goes by code or by person (R18.9: the person's close lands on the
    /// Bar whatever the share). A person's close of a placed Meeting counts it as hidden, so the
    /// neighbour grows into the room, unless a view window still shows the meeting.
    struct ClosePlan: Equatable {
        var event: Event
        var neighbourTakesRoom: Bool
    }

    static func closePlan(byPerson: Bool, facts: Facts) -> ClosePlan {
        let room = byPerson && facts.arranged && facts.inMeeting && facts.placesMeeting && !facts.viewWindowsOpen
        return ClosePlan(event: byPerson ? .windowClosedByPerson : .windowClosedByCode, neighbourTakesRoom: room)
    }
}
