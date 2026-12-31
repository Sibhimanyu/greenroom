//
//  DisplayChangeRules.swift
//  Greenroom
//
//  What follows a display being plugged in or pulled out: the words in the log,
//  whether to wait for a start to finish, open what is missing or leave windows alone,
//  and whether the Meeting is still hidden after a Snap Back. A display change is not
//  a placing pass (R45): windows stay, only a piece that is not open yet opens. Spec:
//  docs/specs/display-changes.md. Pure: Foundation only. The coordinator
//  (`displaysChanged`) carries out what this says.
//
import Foundation

enum DisplayChange {

    /// The log line for one settled change. `now` is the names of the displays there are.
    static func logLine(removed: Int, added: Int, setChanged: Bool, now: String) -> String {
        guard setChanged else {
            return "Display settings changed (resolution or arrangement). Now: \(now)."
        }
        var parts: [String] = []
        if removed > 0 { parts.append("\(removed) unplugged") }
        if added > 0 { parts.append("\(added) connected") }
        return "Displays changed (\(parts.joined(separator: ", "))). Now: \(now)."
    }

    /// One display as far as a change of it matters.
    struct Shape: Equatable {
        var id: String
        var frame: CGRect
        var scale: Double
        /// The display it shows the same picture as.
        var mirrors: String?
        var main: Bool
    }

    /// The same displays, set the same way: macOS says \u{201C}settings changed\u{201D} for much else (nothing to do, and
    /// nothing to log).
    static func same(_ a: [Shape], _ b: [Shape]) -> Bool {
        a.sorted { $0.id < $1.id } == b.sorted { $0.id < $1.id }
    }

    /// No display event for `quietFor` seconds, and none half done.
    static func isStill(reconfiguring: Bool, since: TimeInterval, quietFor: TimeInterval) -> Bool {
        !reconfiguring && since >= quietFor
    }

    enum FollowUp: Equatable {
        /// A start or stop is running: note it, the start re-tiles at its end.
        case deferToStart
        case nothing
        /// Windows stay where they are; a piece that is not open yet is opened at its rectangle.
        case openMissing(PlacementTrigger)
        /// Windows stay; the log says how to place the layout again.
        case leaveWindows
    }

    /// What to do once the stage, capture display, rescue and readiness card are
    /// looked after (R2).
    static func followUp(isRunning: Bool, stageLive: Bool, joined: Bool, arranges: Bool,
                         setChanged: Bool) -> FollowUp {
        if isRunning { return .deferToStart }
        guard stageLive, joined, arranges else { return .nothing }
        let trigger: PlacementTrigger = setChanged ? .displaysConnectedOrDisconnected : .displaySettingsChanged
        return setChanged ? .openMissing(trigger) : .leaveWindows
    }

    // MARK: What a settled change sets going (R5)

    /// One thing the coordinator does for a settled change, in the order it does them.
    enum Reaction: Equatable {
        /// Say what happened.
        case log(String)
        /// The compositor decides whether its screen capture stays (`DisplayPlan.decide`).
        case tellStage
        /// The compositor is handed its configuration again, so the capture follows the chosen display.
        case refreshCapture
        /// After the burst, bring in any window of ours on no listed screen (R45.7).
        case scheduleRescue
        /// The island or card is drawn on a display that may be gone.
        case syncReadinessCard
        /// What follows, once all that is looked after (R2).
        case followUp(FollowUp)
    }

    /// What the session is doing when the displays settle. Recording, paused or not, is a take inside a live session
    /// and changes nothing here: the picture keeps flowing and windows follow the same rules.
    struct Moment: Equatable {
        var hasStage: Bool
        /// A meeting or a Record session has its picture up.
        var sceneInUse: Bool
        var isRunning: Bool
        var stageLive: Bool
        var joined: Bool
        var arranges: Bool
    }

    /// Everything that follows a settled change, in order. The first four always run (a start or stop does not
    /// postpone them); only the follow-up reads the session.
    static func reactions(removed: Int, added: Int, setChanged: Bool, now: String, moment m: Moment) -> [Reaction] {
        var out: [Reaction] = [.log(logLine(removed: removed, added: added, setChanged: setChanged, now: now))]
        if m.hasStage { out.append(.tellStage) }
        if m.sceneInUse, m.hasStage { out.append(.refreshCapture) }
        out.append(.scheduleRescue)
        out.append(.syncReadinessCard)
        out.append(.followUp(followUp(isRunning: m.isRunning, stageLive: m.stageLive, joined: m.joined,
                                      arranges: m.arranges, setChanged: setChanged)))
        return out
    }

    /// At the end of a start (R3). Whatever the change was, the pieces that are not open yet open, as for a plug or unplug.
    static func openMissingAfterStart(changedDuringStart: Bool, arranges: Bool) -> Bool {
        changedDuringStart && arranges
    }

    /// Whether the Meeting counts as hidden after a re-tile (R4).
    static func hiddenAfterRetile(userInitiated: Bool, layoutStartsHidden: Bool,
                                  hasPlacedSurface: Bool, wasHidden: Bool) -> Bool {
        if userInitiated { return layoutStartsHidden }
        return hasPlacedSurface ? wasHidden : false
    }
}
