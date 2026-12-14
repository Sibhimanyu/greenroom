//
//  StateAuditRules.swift
//  Greenroom
//
//  The pure decisions behind the state audit (docs/specs/studio-recording.md, R30): small rules for
//  the trivial states the owner wants thought through, so nothing is shown that cannot apply, nothing
//  is a dead end and nothing leaks between meetings. Foundation only; the tests compile this file as it is.
//  Spec: studio-recording R30
//
import Foundation

/// R30.15: what Stop Share (the toolbar, the Share menu, the pill's menu) means.
enum ShareStopRules {
    /// While the share really is Greenroom's (`ChannelRules.sharesWithMeeting`: chosen, not refused or ended by Zoom)
    /// it is share off (the Zoom share, the Stage and the recording all follow the target). Otherwise the Zoom
    /// share that is up is Zoom's own display share (nothing chosen, or the chosen one ended and a display was
    /// shared on its own after), and it stops the SDK's way; switching the target off would leave it running (R97.1).
    static func stopsGreenroomShare(sharesWithMeeting: Bool) -> Bool { sharesWithMeeting }

    /// R90.7: Draw is for a picture that is up while the share is real (not chosen but ended by Zoom).
    static func canDraw(pictureUp: Bool, sharing: Bool) -> Bool { pictureUp && sharing }

    /// R92: Draw is absent, not greyed, when it cannot apply. It stays while the tools are open so they can be closed.
    /// Every surface (toolbar, bar, record-only bar) and the sizes they derive from it read this one answer.
    static func showsDraw(canDraw: Bool, drawing: Bool) -> Bool { canDraw || drawing }
}

/// R30.8: the screen the program uses goes away, so the recording must not sit on a name card.
enum ShareEndRules {
    /// The timeline note on the cut's `shot` event (R15.1).
    static let timelineReason = "shareEnded"

    static func logLine(to shot: Shot) -> String {
        "The share ended, so the recording cut to \(shot.label)."
    }

    /// Whether a share exists: someone else's, or the owner's own (the target is not Nothing).
    static func shareExists(remote: Bool, ownSharesNothing: Bool) -> Bool { remote || !ownSharesNothing }

    /// "Share ended" is a change from some share to none, never the state of having none.
    struct Watch: Equatable {
        private(set) var hadShare = false
        mutating func update(shareExists: Bool) -> Bool {
            defer { hadShare = shareExists }
            return hadShare && !shareExists
        }
    }
}

/// R30 (new): a shared window closes, or its app quits.
enum SharedWindowRules {
    /// Two looks a second apart that cannot find the window (a window moving between desktops is never gone
    /// for two looks in a row).
    static let missedLooksToClose = 2

    static func hasClosed(missedLooks: Int) -> Bool { missedLooks >= missedLooksToClose }

    static let toast = "The shared window closed, so sharing stopped."
}

/// R30.12: the Studio shortcut with no live meeting.
enum ShotsShortcutRules {
    enum Target: Equatable { case panel, studioSettings }

    /// The panel needs a meeting (its choices reset at the start); without one the shortcut opens Settings > Studio,
    /// where the starting shot and the overlay choices are.
    static func target(meetingLive: Bool) -> Target { meetingLive ? .panel : .studioSettings }

    /// R36.3: a Record take has a program too, so the panel opens there as well.
    static func target(meetingLive: Bool, recordTakeUp: Bool) -> Target { meetingLive || recordTakeUp ? .panel : .studioSettings }
}
