//
//  QuestionTrack.swift
//  Greenroom
//
//  The pure reading of a take's question log (docs/specs/stage-questions.md Q2.5): per question, when it was asked, the
//  stretches it was on screen (one still up when the take ends runs to the take's end), when it was answered (the last
//  `answered` not followed by `reopened`) and whether it was deleted. The editor's lane, the session timeline and the
//  report all read it, so they cannot disagree. Foundation only; the tests compile this file.
//

import Foundation

struct QuestionTrack: Equatable {
    /// One stretch on screen.
    struct Span: Equatable {
        var start: Double
        var end: Double
        /// Why it went off; nil when it was still up at the take's end.
        var endedBy: QuestionLogEvent.End?
        var length: Double { max(0, end - start) }
    }

    struct Item: Equatable, Identifiable {
        var id: String
        /// The latest words (an edit replaces them).
        var text = ""
        /// The words as first logged, kept when they were edited.
        var originalText = ""
        /// When the words were edited (seconds).
        var editedAt: [Double] = []
        var wasEdited: Bool { !editedAt.isEmpty }
        /// The asker's name; empty for the host's own or when not known.
        var name = ""
        var by: String?
        /// Seconds; 0 for a question that was there before the take began.
        var askedAt: Double?
        var askedBefore = false
        var spans: [Span] = []
        var answeredAt: Double?
        var deleted = false
        /// A private reply was sent (when); its words are never kept.
        var repliedAt: [Double] = []

        /// Where this question first appears on the take: when it first came on screen, else when it was answered, else when asked.
        var firstTime: Double? { spans.first?.start ?? answeredAt ?? askedAt }
        var wasShown: Bool { !spans.isEmpty }
    }

    /// Every question the log mentions, in the order it first appears. Deleted ones are in here (`deleted`) so a reader can tell.
    var items: [Item] = []

    /// Deleted questions are left out everywhere (Q3.3).
    var visible: [Item] { items.filter { !$0.deleted } }

    var isEmpty: Bool { visible.isEmpty }

    /// `events` in time order; `takeEnd` is the take's length in seconds, where a span still open ends.
    static func read(_ events: [QuestionLogEvent], takeEnd: Double) -> QuestionTrack {
        var items: [Item] = []
        var index: [String: Int] = [:]
        /// The span being drawn now: item index and the second it opened.
        var open: [(item: Int, start: Double)] = []

        func slot(_ id: String) -> Int {
            if let i = index[id] { return i }
            items.append(Item(id: id)); index[id] = items.count - 1
            return items.count - 1
        }
        func close(_ item: Int, at t: Double, by end: QuestionLogEvent.End?) {
            guard let k = open.firstIndex(where: { $0.item == item }) else { return }
            let start = open.remove(at: k).start
            items[item].spans.append(Span(start: start, end: max(start, t), endedBy: end))
        }

        for e in events {
            let i = slot(e.id)
            switch e.event {
            case .asked:
                if items[i].askedAt == nil {
                    items[i].askedAt = e.t
                    items[i].askedBefore = e.before ?? false
                    items[i].text = e.text ?? items[i].text
                    if items[i].originalText.isEmpty { items[i].originalText = items[i].text }
                    items[i].name = e.name ?? items[i].name
                    items[i].by = e.by
                }
            case .shown:
                // Only one question is ever on screen: coming on closes whoever was.
                for other in open.map(\.item) where other != i { close(other, at: e.t, by: .replaced) }
                if !open.contains(where: { $0.item == i }) { open.append((i, e.t)) }
            case .offScreen:
                close(i, at: e.t, by: e.end ?? .hidden)
            case .answered:
                items[i].answeredAt = e.t
            case .reopened:
                items[i].answeredAt = nil
            case .replied:
                items[i].repliedAt.append(e.t)
            case .edited:
                if items[i].originalText.isEmpty { items[i].originalText = e.was ?? items[i].text }
                if let t = e.text { items[i].text = t }
                items[i].editedAt.append(e.t)
            case .deleted:
                close(i, at: e.t, by: .deleted)
                items[i].deleted = true
            case .restored:
                items[i].deleted = false
            }
        }
        let end = max(takeEnd, 0)
        for o in open { items[o.item].spans.append(Span(start: o.start, end: max(o.start, end), endedBy: nil)) }
        for k in items.indices { items[k].spans.sort { $0.start < $1.start } }
        return QuestionTrack(items: items)
    }

    /// The question on screen at `time` (a stretch counts from its start up to, not including, its end; a stretch
    /// that is still up counts to its end). Never a deleted one. Used for "this note was taken during a question" (Q2.6).
    func onScreen(at time: Double) -> Item? {
        visible.first { item in item.spans.contains { time >= $0.start && time < $0.end } }
    }
}

enum QuestionWords {
    /// The report's markdown lines for the questions (Q3.3): a heading and one bullet each, in the order they first appear.
    /// Deleted ones are left out; a private reply is never in here (the log has none of its words, Q2.7). Empty without questions.
    static func reportLines(_ track: QuestionTrack, escape: (String) -> String = { $0 }) -> [String] {
        let items = track.visible.filter { $0.firstTime != nil }.sorted { ($0.firstTime ?? 0) < ($1.firstTime ?? 0) }
        guard !items.isEmpty else { return [] }
        var out = ["## Questions from the audience", "", "Each one is timed from the start of the recording.", ""]
        for item in items {
            var parts = ["`\(clock(item.firstTime ?? 0))` \(escape(item.text))"]
            let who = asker(item)
            if !who.isEmpty { parts.append(escape(who)) }
            if let answered = answeredLabel(item) { parts.append(answered) }
            out.append("- " + parts.joined(separator: " \u{00B7} "))
        }
        out.append("")
        return out
    }

    /// "12:48" or "1:02:03".
    static func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// The words cut to `limit` characters at a word, with an ellipsis.
    static func short(_ text: String, limit: Int = 48) -> String {
        let t = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard t.count > limit else { return t }
        let cut = String(t.prefix(limit))
        let atWord = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut
        return (atWord.count > limit / 2 ? atWord : cut) + "\u{2026}"
    }

    /// Who is named on a question: the asker, else the host or co-host who typed it, else nobody.
    static func asker(_ item: QuestionTrack.Item) -> String {
        if !item.name.isEmpty { return item.name }
        return item.by ?? ""
    }

    /// "Answered 12:48", or nil.
    static func answeredLabel(_ item: QuestionTrack.Item) -> String? {
        item.answeredAt.map { "Answered \(clock($0))" }
    }

    /// One line for a list: the words, the name when there is one, how it ended.
    /// "How do I start? \u{00B7} Maya \u{00B7} Answered 12:48"
    static func line(_ item: QuestionTrack.Item) -> String {
        [item.text, asker(item), answeredLabel(item) ?? ""].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }
}
