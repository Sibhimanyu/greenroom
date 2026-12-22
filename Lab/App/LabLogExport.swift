//
//  LabLogExport.swift
//
//  The session's log for people and spreadsheets ("Export log…"): every event of every take, with its take time and,
//  where the take recorded it, the time on the wall. The wall time of an event without its own stamp is worked out from
//  the take's start and resume events, which carry one (pauses are not in take time). Foundation only; tested.
//
import Foundation

struct LabLogRow: Codable, Equatable {
    var take: String
    var takeTime: String
    var takeMs: Int
    /// ISO 8601 with milliseconds; nil for a take that recorded no wall time.
    var absoluteTime: String?
    var device: String?
    var actor: String
    var type: String
    var event: String
    var text: String
    var ok: Bool?
    var detail: String?
    /// The note's moment tag, as it was called.
    var tag: String?

    enum CodingKeys: String, CodingKey {
        case take, takeTime = "take_time", takeMs = "take_ms", absoluteTime = "absolute_time", device, actor, type, event, text, ok, detail, tag
    }
}

enum LabLogExport {
    static func rows(takes: [(take: String, events: [LabEvent], notes: [ScreenroomNote])], deviceNames: [String: String],
                     timeZone: TimeZone = .current, marks: [UUID: LabNoteMark] = [:]) -> [LabLogRow] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = timeZone
        return takes.flatMap { take, events, notes -> [LabLogRow] in
            let ordered = LabEventRules.sorted(events)
            let anchors = ordered.filter { ($0.kind == .recordingStart || $0.kind == .recordingResume) && $0.payload.wall != nil }
            func wall(_ e: LabEvent) -> String? {
                let ms = e.payload.wall ?? anchors.last(where: { $0.t <= e.t }).map { $0.payload.wall! + e.t - $0.t }
                return ms.map { formatter.string(from: Date(timeIntervalSince1970: Double($0) / 1000)) }
            }
            var texts: [String: String] = [:]
            for n in notes { texts[n.id.uuidString] = n.text }
            var tags: [String: LabNoteMark] = [:]
            for n in notes { if let m = marks[n.id] { tags[n.id.uuidString] = m } }
            var noteIDs = Set<String>()
            var rows: [LabLogRow] = ordered.map { e in
                var text = LabTimelineRules.describe(e, deviceNames: deviceNames)
                let mark = e.payload.noteID.flatMap { tags[$0] }
                if let id = e.payload.noteID, let words = texts[id] { text = mark?.line(words) ?? words; noteIDs.insert(id) }
                return LabLogRow(take: take, takeTime: clock(e.t), takeMs: e.t, absoluteTime: wall(e),
                                 device: e.device.map { deviceNames[$0] ?? $0 }, actor: e.actor.rawValue,
                                 type: LabEventRules.category(e).rawValue, event: e.kind.rawValue, text: text,
                                 ok: e.payload.ok, detail: e.payload.detail ?? e.payload.targets.map { $0.map { deviceNames[$0] ?? $0 }.joined(separator: ", ") }
                                     ?? e.payload.target.map { deviceNames[$0] ?? $0 }, tag: mark?.name)
            }
            // A note whose event was lost is still a line of the log.
            for n in notes where !noteIDs.contains(n.id.uuidString) {
                let e = LabEventRules.note(id: n.id.uuidString, at: n.atMs)
                rows.append(LabLogRow(take: take, takeTime: clock(e.t), takeMs: e.t, absoluteTime: wall(e), device: nil,
                                      actor: e.actor.rawValue, type: LabEventCategory.note.rawValue, event: e.kind.rawValue,
                                      text: marks[n.id]?.line(n.text) ?? n.text, tag: marks[n.id]?.name))
            }
            return rows.enumerated().sorted { $0.element.takeMs != $1.element.takeMs ? $0.element.takeMs < $1.element.takeMs : $0.offset < $1.offset }
                .map(\.element)
        }
    }

    /// "01:05.250", with hours from an hour on.
    static func clock(_ ms: Int) -> String {
        let s = ms / 1000
        let tail = String(format: "%02d:%02d.%03d", s / 60 % 60, s % 60, ms % 1000)
        return s >= 3600 ? "\(s / 3600):\(tail)" : tail
    }

    static let header = ["take", "take_time", "take_ms", "absolute_time", "device", "actor", "type", "event", "text", "ok", "detail", "tag"]

    static func csv(_ rows: [LabLogRow]) -> String {
        let lines = [header] + rows.map { r in
            [r.take, r.takeTime, String(r.takeMs), r.absoluteTime ?? "", r.device ?? "", r.actor, r.type, r.event, r.text,
             r.ok.map(String.init) ?? "", r.detail ?? "", r.tag ?? ""]
        }
        return lines.map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// Quoted when it needs it; a cell a spreadsheet would run as a formula gets a leading apostrophe.
    static func field(_ value: String) -> String {
        var v = value
        if let first = v.first, "=+-@\t\r".contains(first) { v = "'" + v }
        guard v.contains(where: { ",\"\n\r".contains($0) }) || v.contains("\r\n") else { return v }
        return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func json(_ rows: [LabLogRow]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(rows)) ?? Data("[]".utf8)
    }
}
