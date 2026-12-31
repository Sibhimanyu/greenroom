//
//  UpcomingRules.swift
//  Greenroom
//
//  One Upcoming on the Mac (spec docs/specs/upcoming.md U13 to U16). Home's My Meetings lists the account's scheduled sessions
//  (from the one store, `CrewInviteClient.plans`) beside the Zoom meetings this Mac already reads itself,
//  in time order. Pure, Foundation only, so the test target compiles it as it is.
//
import Foundation

enum UpcomingRules {
    /// A scheduled session from the service's list (Stage or Meeting).
    struct StageRow: Equatable, Identifiable {
        var id: String
        var title: String
        var start: Date
        /// The Zoom meeting this session is linked to, when the service says so (one-session S29).
        var zoomMeetingId: String?
        /// `owner` (mine) or `hosting` (somebody else's that names me Host).
        var relation: String
        /// `stage` or `meeting`.
        var mode: String = "stage"
    }

    /// One line of the My Meetings list.
    enum Row: Equatable, Identifiable {
        case meeting(ScheduledEntry)
        case stage(StageRow)

        var id: String {
            switch self {
            case .meeting(let e): return e.id
            case .stage(let s): return "stage-\(s.id)"
            }
        }
    }

    /// The service's items as picker rows: the sessions I own or host, scheduled or live. Zoom rows are skipped (this Mac reads Zoom
    /// itself), and so are sessions I am only invited to (crew join those from the web). Nil when the body is not what the route answers.
    static func decode(_ data: Data) -> [StageRow]? {
        CrewInviteRules.decodeUpcoming(data).map { stageRows($0.sessions) }
    }

    static func stageRows(_ sessions: [CrewInviteRules.Plan]) -> [StageRow] {
        sessions.compactMap { p in
            guard p.invitedTo == nil, p.state == CrewInviteRules.stateScheduled || p.state == CrewInviteRules.stateLive else { return nil }
            return StageRow(id: p.id, title: p.title.isEmpty ? (p.mode == CrewInviteRules.modeMeeting ? "Meeting" : "Stage session") : p.title,
                            start: p.plannedAt, zoomMeetingId: p.zoomMeetingId.isEmpty ? nil : p.zoomMeetingId,
                            relation: p.hostingFor == nil ? "owner" : "hosting", mode: p.mode)
        }
    }

    /// The list: the personal room pinned first, then Zoom meetings and Stage sessions by start time; a meeting with no
    /// time (no fixed time) goes after the timed ones in Zoom's order. A Stage session linked to a Zoom meeting this Mac
    /// lists is the one row: the meeting stays (Start keeps working on it), the Stage row is dropped.
    static func rows(entries: [ScheduledEntry], stage: [StageRow]) -> [Row] {
        let zoomIds = Set(entries.compactMap { e -> String? in if case .meeting(let m) = e { return String(m.id) } else { return nil } })
        var pinned: [Row] = [], timed: [(Date, Int, Row)] = [], untimed: [Row] = []
        var order = 0
        for e in entries {
            switch e {
            case .personalRoom: pinned.append(.meeting(e))
            case .meeting(let m):
                if let t = m.startTime { timed.append((t, order, .meeting(e))); order += 1 } else { untimed.append(.meeting(e)) }
            }
        }
        for s in stage where s.zoomMeetingId.map({ !zoomIds.contains($0) }) ?? true {
            timed.append((s.start, order, .stage(s))); order += 1
        }
        timed.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        return pinned + timed.map(\.2) + untimed
    }

    /// A session row's words in the picker: its tag, title and time.
    static func label(_ s: StageRow) -> String {
        let when = s.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        return "\(CrewInviteRules.tag(mode: s.mode, zoomMeetingId: s.zoomMeetingId ?? "")) \u{2014} \(s.title) \u{2014} \(when)"
    }

    /// The tag a listed Zoom meeting carries when a scheduled session is tied to it ("" when none: it gets "Set up").
    static func meetingTag(_ meetingID: String, stage: [StageRow]) -> String {
        stage.first { $0.zoomMeetingId == meetingID }.map { CrewInviteRules.tag(mode: $0.mode, zoomMeetingId: meetingID) } ?? ""
    }

    static let path = "/api/schedule/upcoming"
}
