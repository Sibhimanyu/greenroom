//
//  MeetingStartRules.swift
//  Greenroom
//
//  The plan of a meeting start, with no AppKit (docs/specs/session-phase.md, follow-up): which steps run for this
//  start and in what order, when a start is refused before any step runs, and what a start that ends early takes
//  down. `MeetingStart` runs the plan; `StartChoreography` holds the surfaces and the words. Foundation only, so
//  the test target compiles it as it is.
//
import Foundation

enum MeetingStartRules {

    enum Mode: Equatable { case create, join, record }

    // MARK: Refused before any step runs

    /// What the coordinator knows when Start is pressed.
    struct Facts: Equatable {
        var mode: Mode
        /// A join by number and link from Home (studio-recording R17).
        var isGuestJoin: Bool
        /// Greenroom's own Zoom client is ready; it sends the picture, so every meeting needs it.
        var sdkReady: Bool
        var routeUsesGreenroomApp: Bool
        /// The sign-in lacks a permission (the Home warning).
        var needsMorePermission: Bool
        var hostingReady: Bool
        var hasMeetingNumber: Bool
    }

    enum Refusal: Equatable {
        case sdkNotReady
        case needsMorePermission
        case cannotCreate
        case noMeetingChosen
    }

    /// In the order the checks run. Record mode never gets here (it has its own flow).
    static func refusal(_ facts: Facts) -> Refusal? {
        guard facts.mode != .record else { return nil }
        if !facts.sdkReady { return .sdkNotReady }
        // The permission gap belongs to the sign-in; your own Zoom apps don't need it. Not for a join:
        // that gap is about the REST scopes (hosting, lists); a join needs only the SDK.
        if !facts.isGuestJoin, facts.routeUsesGreenroomApp, facts.needsMorePermission { return .needsMorePermission }
        switch facts.mode {
        case .record: return nil
        case .create: return facts.hostingReady ? nil : .cannotCreate
        case .join: return (facts.isGuestJoin || facts.hasMeetingNumber) ? nil : .noMeetingChosen
        }
    }

    // MARK: The steps

    /// The named steps of a start, as `MeetingStart` runs them.
    enum Step: String, CaseIterable, Equatable {
        /// Open the apps a workspace asks for (the island marks it skipped when none).
        case workspace
        /// The picture up and installed as the meeting's video, before the meeting opens; the REST create and
        /// the SDK auth overlap with it. The one true dependency: first frame before the meeting client starts.
        case picture
        /// Zoom's own recording turned on before the meeting begins (not for a join: that setting is the host's).
        case localRecording
        /// Create and host, or join.
        case meeting
        /// Done only on Zoom's word: still in the meeting.
        case confirmMeeting
        /// The surfaces change over: the bar (or the Meeting window) takes the island's place.
        case goLive
        /// Cues listens only now, in a live meeting.
        case cues
        /// The tape, when the setting says so.
        case autoRecord
        /// Marked on whether this start's placement pass ran to its end.
        case tiling
        /// Readiness cleared; a display change during the start is acted on.
        case settle
    }

    struct Plan: Equatable {
        var mode: Mode
        var isGuestJoin: Bool
        var arranges: Bool
        var autoRecord: Bool
        var steps: [Step]
    }

    static func plan(mode: Mode, isGuestJoin: Bool, arranges: Bool, autoRecord: Bool) -> Plan {
        var steps: [Step] = [.workspace, .picture]
        if !isGuestJoin { steps.append(.localRecording) }
        steps += [.meeting, .confirmMeeting, .goLive, .cues]
        if autoRecord { steps.append(.autoRecord) }
        steps += [.tiling, .settle]
        return Plan(mode: mode, isGuestJoin: isGuestJoin, arranges: arranges, autoRecord: autoRecord, steps: steps)
    }

    // MARK: How a start that did not go live ends

    enum EndAction: Equatable {
        /// Cancel, or End while it was starting (including a step that surfaced it as another error):
        /// nothing to report, the surface goes away with the start.
        case abandon
        /// A step failed: say so, put Home back, and unwind.
        case fail
    }

    static func endAction(isCancellation: Bool, stopping: Bool) -> EndAction {
        (isCancellation || stopping) ? .abandon : .fail
    }

    /// What a failure takes down and shows. An abandoned start has none of it: `stop()` closes its own surfaces.
    struct Unwind: Equatable {
        /// The failed step in red on the island, with Try again and Close.
        var showsFailureOnIsland: Bool
        /// A notification with the words.
        var notifies: Bool
        /// Home comes back (the failure left it hidden).
        var restoresHome: Bool
        /// The same teardown as End Session, minus closing the island's failure.
        var tearsDown: Bool
    }

    static func unwind(_ action: EndAction) -> Unwind {
        switch action {
        case .abandon: return Unwind(showsFailureOnIsland: false, notifies: false, restoresHome: false, tearsDown: false)
        case .fail: return Unwind(showsFailureOnIsland: true, notifies: true, restoresHome: true, tearsDown: true)
        }
    }
}
