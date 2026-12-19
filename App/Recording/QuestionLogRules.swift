//
//  QuestionLogRules.swift
//  Greenroom
//
//  How the question log is MADE (docs/specs/stage-questions.md Q2): one pure function compares the list before and after
//  a change and says what happened, so nothing in the UI keeps a second count. `QuestionsService` calls it from the one
//  place its list is replaced and hands the events to the recorder, which stamps them with its own clock.
//  Foundation only; the tests compile this file.
//

import Foundation

enum QuestionLogRules {

    // MARK: Stamping

    /// The wall clock as the log writes it: local time with its offset, "2026-12-16T10:30:12+05:30".
    static func timeOfDay(_ date: Date, in zone: TimeZone = .current) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = zone
        return f.string(from: date)
    }

    /// The log's time of day back to a date ("2026-12-16T10:30:12+05:30"); nil when it is not that shape.
    static func parseTimeOfDay(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }

    /// An event with the take's position (seconds, rounded to the millisecond) and the wall time.
    static func stamped(_ event: QuestionLogEvent, t: Double, now: Date, in zone: TimeZone = .current) -> QuestionLogEvent {
        var e = event
        e.t = (max(0, t.isFinite ? t : 0) * 1000).rounded() / 1000
        e.at = timeOfDay(now, in: zone)
        return e
    }

    private static func event(_ kind: QuestionLogEvent.Kind, _ q: AudienceQuestion, by: String? = nil,
                              end: QuestionLogEvent.End? = nil) -> QuestionLogEvent {
        QuestionLogEvent(t: 0, at: "", event: kind, id: q.id, text: nil, name: nil, by: by, end: end, before: nil)
    }

    private static func asked(_ q: AudienceQuestion, before: Bool) -> QuestionLogEvent {
        var e = event(.asked, q, by: q.author.isEmpty ? (q.addedBy.isEmpty ? nil : q.addedBy) : q.author)
        e.text = q.text
        e.name = q.name
        if before { e.before = true }
        return e
    }

    private static func ordered(_ all: [AudienceQuestion]) -> [AudienceQuestion] {
        all.sorted { ($0.created, $0.id) < ($1.created, $1.id) }
    }

    // MARK: A change

    /// What happened between two lists of the same session, in the order it happened: first whatever left the screen, then the
    /// rest. `by` is who did it ("Host"), nil when it is not known (a change that came back from the service). The events carry
    /// no time yet (`stamped`). A question that appears is `asked` first (and then whatever state it arrived in); one that
    /// disappears is not "deleted" (a new visit empties the list; only the one on screen goes off it); one that arrives already deleted is not logged at all. A private reply is logged as the
    /// fact that it was sent, never its words (Q2.7).
    static func events(from old: [AudienceQuestion], to new: [AudienceQuestion], by: String?) -> [QuestionLogEvent] {
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newByID = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Someone else comes on screen in this same change: whoever goes off it was replaced, not hidden.
        let comingOn = new.contains { $0.status == .shown && (oldByID[$0.id].map { $0.status != .shown } ?? true) }

        var leaving: [QuestionLogEvent] = []
        var rest: [QuestionLogEvent] = []

        for q in ordered(Array(newByID.values)) {
            if let was = oldByID[q.id] {
                let (off, other) = transition(q, from: was.status, to: q.status, replaced: comingOn, by: by)
                leaving += off
                rest += other
                if q.text != was.text {
                    var e = event(.edited, q, by: by)
                    e.text = q.text
                    e.was = was.text
                    rest.append(e)
                }
                if !q.reply.isEmpty, q.reply != was.reply { rest.append(event(.replied, q, by: by)) }
            } else {
                guard q.status != .hidden else { continue }
                rest.append(asked(q, before: false))
                rest += transition(q, from: .new, to: q.status, replaced: comingOn, by: by).1
                if !q.reply.isEmpty { rest.append(event(.replied, q, by: by)) }
            }
        }
        // A question that is simply gone (a new visit, a new room) was not deleted by anybody; only the screen is cleared.
        for q in ordered(old) where newByID[q.id] == nil && q.status == .shown {
            leaving.append(event(.offScreen, q, by: by, end: .hidden))
        }
        return leaving + rest
    }

    /// One question's status step, as events: what leaves the screen, and the rest.
    private static func transition(_ q: AudienceQuestion, from: QuestionStatus, to: QuestionStatus, replaced: Bool,
                                   by: String?) -> (leaving: [QuestionLogEvent], rest: [QuestionLogEvent]) {
        guard from != to else { return ([], []) }
        var leaving: [QuestionLogEvent] = []
        var rest: [QuestionLogEvent] = []
        if from == .shown {
            let end: QuestionLogEvent.End = to == .answered ? .answered : to == .hidden ? .deleted : (replaced ? .replaced : .hidden)
            leaving.append(event(.offScreen, q, by: by, end: end))
        }
        if from == .hidden { rest.append(event(.restored, q, by: by)) }
        let open = from == .hidden ? QuestionStatus.new : from
        if open == .answered, to != .answered, to != .hidden { rest.append(event(.reopened, q, by: by)) }
        if to == .answered, open != .answered { rest.append(event(.answered, q, by: by)) }
        if to == .hidden { rest.append(event(.deleted, q, by: by)) }
        if to == .shown { rest.append(event(.shown, q, by: by)) }
        return (leaving, rest)
    }

    // MARK: The edges of a take

    /// A recording starts (Q2.3): the questions that are open are written as already there (`asked`, `before`), and `shown`
    /// for the one on screen, all at 0, so each take is complete on its own. Answered and deleted ones are not open and are
    /// not written (`completing` adds an answered one if it is reopened later).
    static func seed(_ questions: [AudienceQuestion]) -> [QuestionLogEvent] {
        let open = ordered(questions).filter { $0.status == .new || $0.status == .shown }
        var out = open.map { asked($0, before: true) }
        if let on = QuestionsRules.shown(in: open) {
            var e = event(.shown, on)
            e.before = true
            out.append(e)
        }
        return out
    }

    /// The session ended (or the room was lost) with a question on screen: it is off the screen now, and still open.
    static func sessionEnded(_ questions: [AudienceQuestion]) -> [QuestionLogEvent] {
        ordered(questions).filter { $0.status == .shown }.map { event(.offScreen, $0, end: .hidden) }
    }

    /// Makes a take complete on its own: an event about a question the log has not introduced (an answered one that is
    /// reopened, one that was there before a take began and was not open then) gets its `asked` (`before`) put in front.
    /// `known` is the ids the take's log already has; `lookup` is where the words come from. Returns the events to write and
    /// the new `known`. Nothing is added for a question whose words are not in `lookup`.
    static func completing(_ events: [QuestionLogEvent], known: Set<String>,
                           lookup: [AudienceQuestion]) -> (events: [QuestionLogEvent], known: Set<String>) {
        var known = known
        var out: [QuestionLogEvent] = []
        for e in events {
            if e.event != .asked, !known.contains(e.id), let q = lookup.first(where: { $0.id == e.id }) {
                out.append(asked(q, before: true))
            }
            known.insert(e.id)
            out.append(e)
        }
        return (out, known)
    }

    // MARK: The actions Q4 needs (Q1)

    /// Reopen: an answered question goes back to Open (it is not shown). Anything else: nothing.
    static func reopenChanges(id: String, in all: [AudienceQuestion]) -> [QuestionStatusChange] {
        all.first(where: { $0.id == id })?.status == .answered ? [QuestionStatusChange(id: id, status: .new)] : []
    }

    /// Restore (the Undo of a delete): a deleted question goes back to Open. Anything else: nothing.
    static func restoreChanges(id: String, in all: [AudienceQuestion]) -> [QuestionStatusChange] {
        all.first(where: { $0.id == id })?.status == .hidden ? [QuestionStatusChange(id: id, status: .new)] : []
    }
}
