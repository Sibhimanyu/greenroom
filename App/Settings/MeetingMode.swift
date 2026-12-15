//
//  MeetingMode.swift
//  Greenroom
//
//  The one up-front decision in the single-button flow. Its own file so the test
//  target can compile it with the saved settings (docs/specs/saved-settings.md D7).
//  Foundation only. Moved unchanged from CoordinatorController.swift.
//
import Foundation

/// The one up-front decision in the single-button flow: does Start create
/// a fresh meeting, or start one of your scheduled meetings?
enum MeetingMode: String, CaseIterable, Identifiable {
    case create, join
    /// No meeting: the Webcam page's picture recorded to this Mac. See
    /// `startRecordingFlow`.
    case record
    /// Record, plus the Presentation source (docs/specs/stage-mode.md S1).
    case stage

    var id: String { rawValue }

    /// The raw value "join" is what older versions saved, so it keeps loading
    /// into the My Meetings tab.
    static let scheduledHelp = "Your personal room and the meetings scheduled on your Zoom account. To join someone else\u{2019}s meeting, use the Zoom app."

    var label: String {
        switch self {
        case .create: return "New Meeting"
        case .join: return "My Meetings"
        case .record: return "Record"
        case .stage: return "Stage"
        }
    }

    /// A Record-style session (no Zoom meeting): Record and Stage. The one answer to "is this Record?" for a
    /// `MeetingMode`; Stage only adds the Presentation source.
    var isRecordStyle: Bool { self == .record || self == .stage }

    /// R107: the top switch's tab this mode belongs to.
    var tab: HomeTab {
        switch self {
        case .create, .join: return .meeting
        case .record: return .record
        case .stage: return .stage
        }
    }
}

/// R107: the top switch. New and My Meetings were two tabs for one thing, a
/// meeting; now one Meeting tab whose picker says which meeting (a new one
/// first, then the personal room and the scheduled ones). Record and Stage
/// (stage-mode S1) are tabs of their own. `MeetingMode` stays the one truth
/// for what Start does; the tab is read from it.
enum HomeTab: String, CaseIterable, Identifiable {
    case meeting, record, stage

    var id: String { rawValue }

    var label: String {
        switch self {
        case .meeting: return "Meeting"
        case .record: return "Record"
        case .stage: return "Stage"
        }
    }

    /// R115.5: a session fixes what it is for, so the switch holds still while one is up (a meeting, a Record take or a
    /// stage, starting or live): the current tab stays, the others cannot be picked.
    static func isPickable(_ tab: HomeTab, current: HomeTab, sessionUp: Bool) -> Bool { !sessionUp || tab == current }
    static let lockedHelp = "End the session to switch."

    /// The mode a click on this tab gives: Meeting returns to the kind of
    /// meeting last picked (a new one when none was).
    func mode(lastMeeting: MeetingMode) -> MeetingMode {
        switch self {
        case .meeting: return lastMeeting.tab == .meeting ? lastMeeting : .create
        case .record: return .record
        case .stage: return .stage
        }
    }
}
