//
//  RecordingFactsRules.swift
//  Greenroom
//
//  What the Mac tells the library about the recording of a saved session, so the web page can lay clips, questions and notes on the
//  video's own clock (docs/specs/session-timeline.md T3): where the recording began on the wall clock, the clips, and for each
//  audience question when it was asked, when it was on screen and when it was marked answered. Everything is seconds from the take's
//  first frame, pauses removed: the clock of the notes, the chat and the question log. Pauses are NOT sent (the Mac keeps no list of them
//  after the take), so the page never maps a wall-clock time onto the video by itself.
//  Foundation only; the tests compile this file.
//

import Foundation

enum RecordingFactsRules {

    /// One marked clip, as the clip sidecar holds it (milliseconds into the recording file).
    struct Clip: Equatable {
        var id: String
        var startMs: Int
        var endMs: Int
        var markedAt: Date
    }

    /// The question log's events become, per question, a point of asking, the stretches on screen, and the answered moment.
    struct Question: Equatable {
        var id: String
        var asked: Double?
        var shows: [[Double?]]
        var answered: Double?
    }

    /// Questions from a take's log, in the order they were first mentioned. A question asked or shown before the recording began has no
    /// asking time (`asked` nil); one still on screen when the take ended has an open end (nil).
    static func questions(from events: [QuestionLogEvent]) -> [Question] {
        var order: [String] = []
        var by: [String: Question] = [:]
        var open: [String: Double] = [:]
        for e in events.sorted(by: { $0.t < $1.t }) {
            var q = by[e.id] ?? Question(id: e.id, asked: nil, shows: [], answered: nil)
            if by[e.id] == nil { order.append(e.id) }
            switch e.event {
            case .asked:
                if e.before != true { q.asked = e.t }
            case .shown:
                if open[e.id] == nil { open[e.id] = e.t }
            case .offScreen:
                if let s = open.removeValue(forKey: e.id) { q.shows.append([s, max(s, e.t)]) }
            case .answered:
                q.answered = e.t
            case .reopened:
                q.answered = nil
            case .deleted:
                q.asked = nil; q.shows = []; q.answered = nil; open.removeValue(forKey: e.id)
            case .replied, .edited, .restored:
                break
            }
            by[e.id] = q
        }
        for (id, s) in open { by[id]?.shows.append([s, nil]) }
        return order.compactMap { by[$0] }.filter { $0.asked != nil || !$0.shows.isEmpty || $0.answered != nil }
    }

    /// When the recording began on the wall clock: any logged event's time of day minus its seconds into the recording. Nil with no event.
    static func startOfRecording(from events: [QuestionLogEvent], parse: (String) -> Date? = { QuestionLogRules.parseTimeOfDay($0) }) -> Date? {
        for e in events where e.before != true {
            if let d = parse(e.at) { return d.addingTimeInterval(-e.t) }
        }
        return nil
    }

    /// The body's `recording` object for `POST /api/library/sessions`; nil when there is nothing to tell.
    static func facts(startedAt: Date?, lengthSeconds: Double?, clips: [Clip], events: [QuestionLogEvent]) -> [String: Any]? {
        let qs = questions(from: events)
        guard startedAt != nil || !clips.isEmpty || !qs.isEmpty else { return nil }
        var o: [String: Any] = [:]
        if let startedAt { o["startedAt"] = Int(startedAt.timeIntervalSince1970 * 1000) }
        if let lengthSeconds, lengthSeconds > 0 { o["length"] = (lengthSeconds * 1000).rounded() / 1000 }
        o["clips"] = clips.prefix(100).filter { $0.endMs > $0.startMs && $0.startMs >= 0 }.map {
            ["id": $0.id, "start": Double($0.startMs) / 1000, "end": Double($0.endMs) / 1000, "at": Int($0.markedAt.timeIntervalSince1970 * 1000)] as [String: Any]
        }
        o["questions"] = qs.prefix(300).map { q -> [String: Any] in
            [
                "id": q.id,
                "asked": q.asked.map { $0 as Any } ?? NSNull(),
                "shows": q.shows.prefix(20).map { s in [s[0].map { $0 as Any } ?? NSNull(), s[1].map { $0 as Any } ?? NSNull()] },
                "answered": q.answered.map { $0 as Any } ?? NSNull(),
            ]
        }
        return o
    }
}
