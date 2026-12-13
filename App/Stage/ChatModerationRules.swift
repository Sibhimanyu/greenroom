//
//  ChatModerationRules.swift
//  Greenroom
//
//  The pure rules for moderating what the chat overlay shows (docs/specs/studio-recording.md, R22).
//  Moderation sits between "a qualifying message" (`OverlayRules.admit`, R21.2) and "on the overlay";
//  the Zoom chat itself is never touched. Each message has one state: pending (waiting for Show),
//  shown, skipped, hidden (never returns), heldByFilter (a word matched; never queued, reviewed from
//  the strip) or expired (waited over two minutes). `ChatModeration` is that state machine as a value;
//  `strip` is what the Studio panel lists; `overlayMessages` is all the overlay may draw. Foundation
//  only; the tests compile this file as it is. Times are seconds on one clock (host `systemUptime`).
//

import Foundation

enum ChatMessageState: Equatable {
    case pending, shown, skipped, hidden, heldByFilter, expired
}

enum ChatModerationRules {

    // MARK: Constants

    /// R22.6: a message waiting longer than this drops out of the queue quietly.
    static let waitLimit: TimeInterval = 120
    /// Memory of the state machine: the newest this many messages are kept.
    static let keepLimit = 200
    /// R22.4: the owner's list stays small.
    static let maxOwnerWords = 50

    /// R22.4: a short list of clearly offensive words, kept here, not in a file. The owner adds their own.
    static let builtInWords: [String] = [
        "fuck", "fucking", "fucker", "shit", "shitty", "bitch", "asshole", "bastard",
        "dick", "cunt", "slut", "whore", "wanker", "prick", "twat",
    ]

    // MARK: The word filter (R22.4)

    /// The words of a text, lowercased and diacritic-folded, split on anything that is not a letter or
    /// a digit (so "spoiler!" has the word "spoiler" and "spoilers" does not).
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// True when the text holds a built-in word or an owner entry as whole words, ignoring case. An entry
    /// of two or more words matches that run of words.
    static func matches(_ text: String, ownerWords: [String]) -> Bool {
        let hay = words(text)
        guard !hay.isEmpty else { return false }
        let entries = builtInWords.map { [$0] } + ownerWords.map(words)
        for entry in entries where !entry.isEmpty && entry.count <= hay.count {
            for start in 0...(hay.count - entry.count) where Array(hay[start..<start + entry.count]) == entry { return true }
        }
        return false
    }

    /// The owner's words as kept: trimmed, lowercased, no blanks, no repeats, at most `maxOwnerWords`.
    static func tidy(_ words: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for w in words {
            let t = w.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !t.isEmpty, seen.insert(t).inserted { out.append(t) }
            if out.count == maxOwnerWords { break }
        }
        return out
    }

    // MARK: Words and keys for the strip (R22.2, R22.4)

    static func waitingTitle(_ waiting: Int) -> String {
        waiting > 0 ? "Chat \u{00B7} \(waiting) waiting" : "Chat"
    }

    static func heldLine(_ held: Int) -> String? {
        held > 0 ? "\(held) held by the filter" : nil
    }

    enum Key: Equatable { case show, skip }

    /// R22.2: Return (or the keypad's Enter) shows the top waiting message, Delete (back or forward) skips it.
    static func key(keyCode: UInt16, holdsChordModifier: Bool) -> Key? {
        guard !holdsChordModifier else { return nil }
        switch keyCode {
        case 36, 76: return .show
        case 51, 117: return .skip
        default: return nil
        }
    }
}

/// One row of the strip: a message by name and text.
struct ChatRow: Equatable, Identifiable {
    let id: String
    let sender: String
    let text: String
}

/// What the Studio panel's "Chat" strip lists (R22.2, R22.3, R22.4), each newest first.
struct ChatStrip: Equatable {
    var waiting: [ChatRow] = []
    var shown: [ChatRow] = []
    var held: [ChatRow] = []

    var offersShowAll: Bool { waiting.count >= 2 }
    var title: String { ChatModerationRules.waitingTitle(waiting.count) }
    var heldLine: String? { ChatModerationRules.heldLine(held.count) }
    var isEmpty: Bool { waiting.isEmpty && shown.isEmpty && held.isEmpty }
}

/// The state machine: every message the chat has sent to everyone, with where it stands (R22).
struct ChatModeration: Equatable {
    struct Entry: Equatable {
        var message: OverlayMessage
        var state: ChatMessageState
        /// When it entered the queue (its arrival).
        var queuedAt: TimeInterval
        var shownAt: TimeInterval?
        var hiddenAt: TimeInterval?
    }

    struct Counts: Equatable {
        var waiting = 0
        var held = 0
        var shown = 0
        var offersShowAll: Bool { waiting >= 2 }
    }

    private(set) var entries: [Entry] = []

    /// R22.7: a meeting ended or a new one starts. Nothing of the old chat may reach a new recording,
    /// whether waiting, shown, hidden or held.
    mutating func clear() { entries = [] }

    // MARK: A message arrives (R22.1, R22.4)

    /// A qualifying message. A word-filter match is held (whatever approve says); otherwise it waits for
    /// Show, or goes straight on the overlay when "Approve before showing" is off.
    mutating func receive(_ message: OverlayMessage, settings: OverlaySettings, now: TimeInterval) {
        guard !entries.contains(where: { $0.message.id == message.id }) else { return }
        var entry = Entry(message: message, state: .pending, queuedAt: now)
        if settings.filterOn, ChatModerationRules.matches(message.text, ownerWords: settings.ownerWords) {
            entry.state = .heldByFilter
        } else if !settings.approveFirst {
            entry.state = .shown
            entry.shownAt = now
        }
        entries.append(entry)
        settle(now: now)
        if entries.count > ChatModerationRules.keepLimit { entries.removeFirst(entries.count - ChatModerationRules.keepLimit) }
    }

    // MARK: The owner's decisions (R22.2, R22.3, R22.4)

    /// Show: a waiting message goes on the overlay, stamped now so it rises now (R22.1).
    @discardableResult
    mutating func show(_ id: String, now: TimeInterval) -> Bool {
        guard let i = index(id), isWaiting(entries[i], now: now) else { return false }
        entries[i].state = .shown
        entries[i].shownAt = now
        return true
    }

    /// Skip: a waiting message is dropped and never shows.
    @discardableResult
    mutating func skip(_ id: String, now: TimeInterval) -> Bool {
        guard let i = index(id), isWaiting(entries[i], now: now) else { return false }
        entries[i].state = .skipped
        return true
    }

    /// Show all: every waiting message, oldest first, so the overlay keeps the chat's order. Returns the ids.
    @discardableResult
    mutating func showAll(now: TimeInterval) -> [String] {
        let ids = entries.filter { isWaiting($0, now: now) }.sorted { $0.queuedAt < $1.queuedAt }.map(\.message.id)
        // A millisecond apart, so the overlay (which orders by the stamp) keeps the chat's order.
        for (i, id) in ids.enumerated() { show(id, now: now + Double(i) * 0.001) }
        return ids
    }

    /// Hide: a message on the overlay leaves it, for good.
    @discardableResult
    mutating func hide(_ id: String, now: TimeInterval) -> Bool {
        guard let i = index(id), entries[i].state == .shown else { return false }
        entries[i].state = .hidden
        entries[i].hiddenAt = now
        return true
    }

    /// Show anyway: a message the filter held goes on the overlay.
    @discardableResult
    mutating func showHeld(_ id: String, now: TimeInterval) -> Bool {
        guard let i = index(id), entries[i].state == .heldByFilter else { return false }
        entries[i].state = .shown
        entries[i].shownAt = now
        return true
    }

    /// R22.6: waiting messages older than two minutes become expired.
    mutating func settle(now: TimeInterval) {
        for i in entries.indices where entries[i].state == .pending && now - entries[i].queuedAt >= ChatModerationRules.waitLimit {
            entries[i].state = .expired
        }
    }

    // MARK: Reading

    func state(of id: String) -> ChatMessageState? { index(id).map { entries[$0].state } }

    /// Waiting messages, newest first (R22.2).
    func waiting(now: TimeInterval) -> [OverlayMessage] {
        entries.filter { isWaiting($0, now: now) }.sorted { $0.queuedAt > $1.queuedAt }.map(\.message)
    }

    /// The one Return shows and Delete skips: the newest waiting message.
    func topWaiting(now: TimeInterval) -> OverlayMessage? { waiting(now: now).first }

    /// Messages on the overlay now, latest shown first (R22.3).
    func onRecording() -> [OverlayMessage] {
        entries.filter { $0.state == .shown }.sorted { ($0.shownAt ?? 0) > ($1.shownAt ?? 0) }.map(\.message)
    }

    /// Messages the filter holds, newest first (R22.4).
    func held() -> [OverlayMessage] {
        entries.filter { $0.state == .heldByFilter }.sorted { $0.queuedAt > $1.queuedAt }.map(\.message)
    }

    func counts(now: TimeInterval) -> Counts {
        Counts(waiting: waiting(now: now).count, held: held().count, shown: onRecording().count)
    }

    func strip(now: TimeInterval) -> ChatStrip {
        func rows(_ list: [OverlayMessage]) -> [ChatRow] { list.map { ChatRow(id: $0.id, sender: $0.sender, text: $0.text) } }
        return ChatStrip(waiting: rows(waiting(now: now)), shown: rows(onRecording()), held: rows(held()))
    }

    /// Everything the overlay may draw: the shown messages stamped with when they went on, and the hidden
    /// ones (with `hiddenAt`) so a bubble can fade out; the rules drop them from the window at once.
    func overlayMessages() -> [OverlayMessage] {
        entries.compactMap { e in
            guard e.state == .shown || e.state == .hidden, let at = e.shownAt else { return nil }
            let m = e.message
            return OverlayMessage(id: m.id, sender: m.sender, text: m.text, arrival: at, hiddenAt: e.hiddenAt)
        }
        .sorted { $0.arrival < $1.arrival }
    }

    private func index(_ id: String) -> Int? { entries.firstIndex { $0.message.id == id } }

    private func isWaiting(_ e: Entry, now: TimeInterval) -> Bool {
        e.state == .pending && now - e.queuedAt < ChatModerationRules.waitLimit
    }
}
