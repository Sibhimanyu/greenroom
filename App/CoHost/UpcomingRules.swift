//
//  UpcomingRules.swift
//  Greenroom
//
//  One Upcoming on the Mac (spec docs/specs/upcoming.md U13 to U16). Home's My Meetings lists the account's Stage sessions
//  (the plans the service knows, from GET /api/schedule/upcoming) beside the Zoom meetings this Mac already reads itself,
//  in time order. Pure, Foundation only, so the test target compiles it as it is.
//
import Foundation

enum UpcomingRules {
    /// A Stage session from the service's list (a plan: it has crew).
    struct StageRow: Equatable, Identifiable {
        var id: String
        var title: String
        var start: Date
        /// The Zoom meeting this session is linked to, when the service says so (plans do not store one yet).
        var zoomMeetingId: String?
        /// `owner` (mine) or `hosting` (somebody else's that names me Host).
        var relation: String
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

    /// The service's items: the plan rows I own or host. Zoom rows are skipped (this Mac reads Zoom itself), and so are
    /// sessions I am only invited to (crew join those from the web). Nil when the body is not what the route answers.
    static func decode(_ data: Data) -> [StageRow]? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let items = o["items"] as? [Any] else { return nil }
        return items.compactMap { any -> StageRow? in
            guard let d = any as? [String: Any], (d["kind"] as? String) == "plan",
                  let relation = d["relation"] as? String, relation == "owner" || relation == "hosting",
                  let id = (d["id"] as? String) ?? (d["id"] as? NSNumber)?.stringValue,
                  let ms = (d["start"] as? NSNumber)?.doubleValue ?? (d["plannedAt"] as? NSNumber)?.doubleValue, ms > 0 else { return nil }
            let state = d["state"] as? String ?? "planned"
            guard state == "planned" || state == "live" else { return nil }
            let title = (d["title"] as? String) ?? ""
            let zoom = (d["zoomMeetingId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return StageRow(id: id, title: title.isEmpty ? "Stage session" : title, start: Date(timeIntervalSince1970: ms / 1000), zoomMeetingId: zoom, relation: relation)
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

    /// A Stage row's words in the picker: its title and time, tagged Stage.
    static func label(_ s: StageRow) -> String {
        let when = s.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        return "Stage \u{2014} \(s.title) \u{2014} \(when)"
    }

    static let path = "/api/schedule/upcoming"
}
