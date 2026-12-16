//
//  QuestionsCardRules.swift
//  Greenroom
//
//  What the Questions card shows (docs/specs/stage-questions.md Q1 and Q4): ONE pure model from the service's list to the pile
//  counts, the On screen row, the Open rows, the Answered rows and the buttons of each row. The console draws it, and the
//  co-host page's rules.js (`questionCard`) follows the same rules, tested against the same cases. Foundation only.
//
import Foundation

enum QuestionPile: String, CaseIterable, Equatable {
    case open = "Open"
    case answered = "Answered"
}

/// When a question was marked answered, as this Mac saw it: the wall time always, and the take's clock (seconds into the
/// recording, pauses removed, the question log's clock) when a take was running.
struct AnsweredMoment: Equatable {
    var at: Date
    var take: Double?
}

/// What the Mac has seen change: the answered moments (only while a question is answered) and since when the question on
/// screen has been up. One value, updated in the one place the list is replaced (`QuestionsService.setQuestions`).
struct QuestionMoments: Equatable {
    var answered: [String: AnsweredMoment] = [:]
    var shownSince: [String: Date] = [:]

    /// `take` is the take's clock now, nil when nothing is recording. A question that is already answered the first time it is
    /// seen has no moment (nobody saw it happen); one that is no longer answered, shown or in the list loses its entry.
    mutating func observe(from old: [AudienceQuestion], to new: [AudienceQuestion], take: Double?, now: Date) {
        let before = Dictionary(old.map { ($0.id, $0.status) }, uniquingKeysWith: { a, _ in a })
        var answered: [String: AnsweredMoment] = [:]
        var shown: [String: Date] = [:]
        for q in new {
            if q.status == .answered {
                if let was = before[q.id], was != .answered { answered[q.id] = AnsweredMoment(at: now, take: take) }
                else if let kept = self.answered[q.id] { answered[q.id] = kept }
            }
            if q.status == .shown { shown[q.id] = shownSince[q.id] ?? now }
        }
        self.answered = answered
        self.shownSince = shown
    }
}

enum QuestionsCardRules {

    // MARK: The rows

    enum Control: Equatable {
        case action(QuestionAction)
        case reply
        /// The words become an inline field; Return saves them (Q1.9).
        case edit
    }

    struct Button: Equatable {
        var control: Control
        var title: String
        /// The row's main button (filled).
        var prominent = false
    }

    struct Row: Equatable, Identifiable {
        var id: String
        var text: String
        /// More than three lines' worth: the row clamps it and a click shows all of it.
        var isLong: Bool
        /// The line under the words: who, votes (only while people can vote), how long ago; for the On screen row how long
        /// it has been up; for an Answered row "Answered 12:48".
        var meta: String
        var reply: String
        /// The words were changed by the host or a co-host: a small "Edited" mark.
        var edited = false
        var buttons: [Button]
        var menu: [Button]
    }

    struct Card: Equatable {
        var openCount: Int
        var answeredCount: Int
        var onScreen: Row?
        /// Open, without the one on screen.
        var open: [Row]
        var answered: [Row]
        var showsSwitch: Bool
        var order: QuestionOrder
        var showsVotes: Bool

        func count(_ pile: QuestionPile) -> Int { pile == .open ? openCount : answeredCount }
        func switchTitle(_ pile: QuestionPile) -> String { "\(pile.rawValue) \(count(pile))" }
    }

    static let longTextLimit = 120
    static let onScreenLabel = "On screen"
    static let addTitle = "Add"
    static let youLabel = "You"
    static let undoSeconds: TimeInterval = 5
    static let deletedText = "Question deleted"
    static let undoTitle = "Undo"
    static let sentReplyPrefix = "Replied: "

    /// The whole card from the service's list. `viewer` is who is looking: "Host" on the Mac, whose own questions read "You".
    static func card(_ all: [AudienceQuestion], everyoneSees: Bool, choice: QuestionOrder, moments: QuestionMoments,
                     now: Date, viewer: String? = QuestionsRules.hostAuthor,
                     locale: Locale = .current, zone: TimeZone = .current) -> Card {
        let view = QuestionsRules.listView(everyoneSees: everyoneSees, choice: choice)
        let live = all.filter { $0.status != .hidden }
        let onScreenQ = QuestionsRules.shown(in: live)

        let editButton = Button(control: .edit, title: QuestionsRules.editTitle)
        func row(_ q: AudienceQuestion, _ buttons: [Button], _ menu: [Button], line: [String]) -> Row {
            Row(id: q.id, text: q.text, isLong: q.text.count > longTextLimit,
                meta: line.filter { !$0.isEmpty }.joined(separator: " \u{00B7} "), reply: q.reply, edited: q.edited, buttons: buttons, menu: menu)
        }
        func who(_ q: AudienceQuestion) -> String {
            let name = QuestionsRules.listName(q)
            return viewer != nil && name == viewer ? youLabel : name
        }
        func votes(_ q: AudienceQuestion) -> String { view.showsVotes ? "\(q.votes) \(q.votes == 1 ? "vote" : "votes")" : "" }

        var onScreen: Row?
        if let q = onScreenQ {
            let since = moments.shownSince[q.id]
            onScreen = row(q, [Button(control: .action(.answered), title: "Answered", prominent: true),
                               Button(control: .action(.hide), title: "Hide"), editButton], [],
                           line: [who(q), votes(q), since.map { "up " + upFor(from: $0, now: now) } ?? ""])
        }

        let openQuestions = live.filter { ($0.status == .new || $0.status == .shown) && $0.id != onScreenQ?.id }
        let openSorted = openQuestions.sorted { a, b in
            if view.order == .top, a.votes != b.votes { return a.votes > b.votes }
            return (a.created, a.id) > (b.created, b.id)
        }
        let open = openSorted.map { q in
            row(q, [Button(control: .action(.show), title: "Show", prominent: true),
                    Button(control: .reply, title: q.reply.isEmpty ? QuestionsRules.replyTitle : QuestionsRules.editReplyTitle),
                    editButton],
                [Button(control: .action(.answered), title: "Mark answered"), Button(control: .action(.remove), title: "Delete")],
                line: [who(q), votes(q), ago(created: q.created, now: now)])
        }

        let answeredSorted = live.filter { $0.status == .answered }.sorted { a, b in
            switch (moments.answered[a.id], moments.answered[b.id]) {
            case let (x?, y?) where x.at != y.at: return x.at > y.at
            case (.some, .none): return true
            case (.none, .some): return false
            default: return (a.created, a.id) > (b.created, b.id)
            }
        }
        let answered = answeredSorted.map { q in
            row(q, [], [editButton, Button(control: .action(.reopen), title: "Reopen"), Button(control: .action(.show), title: "Show again"),
                        Button(control: .action(.remove), title: "Delete")],
                line: [who(q), answeredLabel(moments.answered[q.id], locale: locale, zone: zone)])
        }

        return Card(openCount: open.count + (onScreen == nil ? 0 : 1), answeredCount: answered.count,
                    onScreen: onScreen, open: open, answered: answered,
                    showsSwitch: view.showsSwitch, order: view.order, showsVotes: view.showsVotes)
    }

    // MARK: Words

    /// "12:48" or "1:02:03": the recording's clock, as the notes and the question log write it.
    static func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "Answered 12:48" in recording time when a take ran, else "Answered 3:05 PM" (the time of day); "Answered" when the Mac
    /// did not see it happen.
    static func answeredLabel(_ moment: AnsweredMoment?, locale: Locale = .current, zone: TimeZone = .current) -> String {
        guard let moment else { return "Answered" }
        if let take = moment.take { return "Answered " + clock(take) }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = zone
        f.dateStyle = .none
        f.timeStyle = .short
        return "Answered " + f.string(from: moment.at)
    }

    /// How long the question on screen has been up: "just now", "2 min", "1 h".
    static func upFor(from start: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(start))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min" }
        return "\(Int(s / 3600)) h"
    }

    /// How long ago it was asked, from the service's ISO time: "just now", "3 min ago", "2 h ago", "1 d ago". Empty when unreadable.
    static func ago(created: String, now: Date) -> String {
        guard let date = parse(created) else { return "" }
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86400 { return "\(Int(s / 3600)) h ago" }
        return "\(Int(s / 86400)) d ago"
    }

    private static func parse(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)
    }

    static func emptyText(_ pile: QuestionPile, total: Int) -> String {
        if total == 0 { return QuestionsRules.emptyListText }
        return pile == .open ? "No open questions." : "Nothing answered yet."
    }

    // MARK: Delete and Undo (Q1.2)

    struct Undo: Equatable {
        var id: String
        var until: Date
        func isLive(at now: Date) -> Bool { now < until }
    }

    /// The offer made when a question is deleted; nil when it is not in the list (nothing to bring back).
    static func undo(afterDeleting id: String, in all: [AudienceQuestion], now: Date) -> Undo? {
        all.contains { $0.id == id && $0.status != .hidden } ? Undo(id: id, until: now.addingTimeInterval(undoSeconds)) : nil
    }
}
