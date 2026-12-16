//
//  LayoutPlacementRules.swift
//  Greenroom
//
//  When a workspace may move a window (R45). A workspace places windows once: at
//  Start, when the owner chooses a workspace, and when the owner asks (the Snap
//  shortcut or the menu bar's Snap Windows Back). Snap Back is a re-initialisation;
//  in between there is no tug of war. After that a window the owner moved or
//  resized stays where it is, a window the owner closed stays closed, and nothing a
//  workspace does activates an app or takes keyboard focus. Owner, 2026-11-26: "it
//  should only snap back into place when I tell it to ... It should not play tug of
//  war and suddenly change window focus." And 2026-12-15: "This is just initial
//  setup. Snap back is a re-initialization. In between, no tug-of-war."
//
//  A display plugged in or pulled out is not a placing pass: windows stay, and only
//  the pieces that are not open yet are opened. The neighbour that grew into the
//  Meeting's gap is gone: a gap is accepted.
//
//  Every path that moves a window during a meeting asks here first: `LayoutEngine`
//  (apps, Chat, views, Projector, Recording panel), the coordinator (Snap Back,
//  Apply now, a display change, the Meeting coming back) and the Meeting window's
//  one-second loop. Pure: Foundation and CoreGraphics only.
//
import Foundation
import CoreGraphics

/// What asked for windows to be placed.
enum PlacementTrigger: Equatable, CaseIterable {
    /// The Start sequence's own pass.
    case start
    /// Apply now, a Use-layout shortcut, a layout picked from the Present menu.
    case switchedLayout
    /// The Snap shortcut or the menu bar's Snap Windows Back.
    case snapBack
    /// A display plugged in or pulled out. Windows stay where they are; a piece that
    /// is not open yet (a Projector closed by the unplug, a view that never opened)
    /// is opened at its rectangle.
    case displaysConnectedOrDisconnected
    /// The same displays with a new resolution or arrangement, or the Dock or
    /// menu bar changing the usable area. Stranded windows are rescued; nothing
    /// else moves.
    case displaySettingsChanged
    /// The running layout edited in Settings mid-meeting. It is kept for the next
    /// Snap Back; the windows stay put.
    case layoutEdited
    /// A piece's window shows for the first time: an app that launched late, a
    /// view or the Chat opened later.
    case windowAppeared
    /// The Meeting window comes back: from the bar, the speaker-tile shortcut, a
    /// Dock click or a menu choice.
    case meetingShown
    /// The owner moved or resized a window.
    case movedByHand
    /// The Meeting window's one-second follow loop.
    case tick
}

/// Where one window stands against the layout.
enum PlacedWindowState: Equatable, CaseIterable {
    /// There is no window yet (the app has not shown one, the view never opened).
    case neverPlaced
    /// It is where Greenroom last put it, or there is no record saying otherwise.
    case placed
    /// It is somewhere else: the owner dragged or resized it.
    case movedByHand
}

enum LayoutPlacementRules {

    /// The passes the owner asked for, which put every window back (a Projector
    /// the owner moved by hand included, a window the owner closed too).
    static func isExplicit(_ trigger: PlacementTrigger) -> Bool {
        switch trigger {
        case .start, .switchedLayout, .snapBack: return true
        case .displaysConnectedOrDisconnected, .displaySettingsChanged, .layoutEdited, .windowAppeared,
             .meetingShown, .movedByHand, .tick: return false
        }
    }

    /// Does this event move this window to the layout's frame? `ownerClosed`: the owner closed the
    /// window this session; only an explicit pass opens it again.
    static func shouldPlace(_ trigger: PlacementTrigger, _ state: PlacedWindowState, ownerClosed: Bool = false) -> Bool {
        if isExplicit(trigger) { return true }
        switch trigger {
        case .windowAppeared, .meetingShown, .displaysConnectedOrDisconnected:
            return state == .neverPlaced && !ownerClosed
        case .displaySettingsChanged, .layoutEdited, .movedByHand, .tick:
            return false
        case .start, .switchedLayout, .snapBack:
            return true
        }
    }

    /// Does a Projector the owner moved (or took in or out of full screen) stay as they left it? Only
    /// an explicit pass puts it back; every other pass leaves it.
    static func ownerMoveHolds(_ trigger: PlacementTrigger, ownerTookOver: Bool) -> Bool {
        ownerTookOver && !isExplicit(trigger)
    }

    /// Does the pass order windows that are already placed to the front (without
    /// activating Greenroom or taking key)? Only a pass the owner asked for.
    static func raisesPlacedWindows(_ trigger: PlacementTrigger) -> Bool { isExplicit(trigger) }

    /// Placing a window never activates its app or takes keyboard focus: a late
    /// app comes up where the layout puts it, behind what the owner is using.
    static func activatesWhenPlacing(_ trigger: PlacementTrigger) -> Bool { false }

    /// The one focus hand-off a layout makes: at the end of Start, the largest app
    /// on the main display becomes the active app.
    static func handsFocusToMainApp(_ trigger: PlacementTrigger) -> Bool { trigger == .start }

    /// How far (points) a window may sit from where it was placed and still count
    /// as placed: apps round frames, and title bars snap to whole points.
    static let handMoveTolerance: CGFloat = 6

    /// What reading a window's frame gave.
    enum FrameReading: Equatable {
        /// There is no window (not running, closed, never opened).
        case noWindow
        /// There is one, but its frame cannot be read (no Accessibility grant, an app that
        /// does not answer).
        case unreadable
        case frame(CGRect)
    }

    /// Reads a window against the frame Greenroom last placed it at (both in the same coordinate
    /// space). No window is never placed. A window that is there but cannot be read counts as placed
    /// once we placed it (a Chrome the owner dragged without Accessibility must not be taken for a
    /// window that never opened), and as never placed before that.
    static func state(reading: FrameReading, placed: CGRect?, wasPlaced: Bool) -> PlacedWindowState {
        switch reading {
        case .noWindow: return .neverPlaced
        case .unreadable: return wasPlaced ? .placed : .neverPlaced
        case .frame(let current): return state(windowExists: true, current: current, placed: placed)
        }
    }

    /// Reads a window against the frame Greenroom last placed it at (both in the
    /// same coordinate space). No window is never placed; an open window with no
    /// record either way counts as placed.
    static func state(windowExists: Bool, current: CGRect?, placed: CGRect?) -> PlacedWindowState {
        guard windowExists else { return .neverPlaced }
        guard let current, let placed else { return .placed }
        let t = handMoveTolerance
        let moved = abs(current.minX - placed.minX) > t || abs(current.minY - placed.minY) > t
            || abs(current.width - placed.width) > t || abs(current.height - placed.height) > t
        return moved ? .movedByHand : .placed
    }
}

// MARK: - Placement runs

/// Numbers each placing run. A task that waits (an app that takes 20 s to show its first window) holds
/// its run's number and asks `isCurrent` before it moves anything: a newer run (Snap Back, another
/// workspace, a stop) cancels it, so a late window never lands on top of a newer decision.
struct PlacementRun: Equatable {
    private(set) var number = 0
    /// Earlier runs whose unfinished work still counts (Snap Back during a start: the apps still launching are placed).
    private var carried: Set<Int> = []

    /// Starts a run; every earlier run is stale from now on.
    mutating func begin() -> Int { number += 1; carried.removeAll(); return number }

    /// Starts a run that keeps the earlier runs' unfinished work alive (Snap Back during a start).
    mutating func beginCarryingOver() -> Int { carried.insert(number); number += 1; return number }

    /// Ends every run without starting one (the session is over).
    mutating func cancelAll() { number += 1; carried.removeAll() }

    func isCurrent(_ run: Int) -> Bool { run == number || carried.contains(run) }
}

// MARK: - What the owner closed

/// The windows the owner closed this session. Only an explicit pass opens one again; a display change, the
/// Meeting coming back or a late window leaves it closed. A window we closed ourselves (a display going away,
/// the session ending) is not here: it is missing, not closed by the owner.
struct ClosedByOwner: Equatable {
    enum Surface: Hashable { case projector, recordingPanel, view(MeetingView) }

    private var closed: Set<Surface> = []

    func contains(_ surface: Surface) -> Bool { closed.contains(surface) }
    mutating func ownerClosed(_ surface: Surface) { closed.insert(surface) }
    /// The window is open again (the owner opened it, or a pass did).
    mutating func opened(_ surface: Surface) { closed.remove(surface) }
    /// An explicit pass starts over.
    mutating func explicitPass() { closed.removeAll() }
    mutating func reset() { closed.removeAll() }
}
