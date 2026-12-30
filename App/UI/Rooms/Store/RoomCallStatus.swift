//
//  RoomCallStatus.swift
//  Greenroom Rooms
//
//  Is this room's call on (day 29): the one value behind the Zoom mark beside the room's name, its card, and the row
//  in the bar's More menu. Made from what the room already knows (`RoomCallStatusMaking`). Foundation only.
//

import Foundation

/// What the room has seen of its call in this opening: since when it is up, and whether it ever was.
struct RoomCallSeen: Equatable {
    private(set) var since: Date?
    private(set) var was = false

    /// A connection being found again is still the same call.
    mutating func follow(isCall: Bool, now: Date) {
        guard isCall else { since = nil; return }
        since = since ?? now
        was = true
    }
}

struct RoomCallStatus: Equatable {
    enum State: Equatable { case starting, on, reconnecting, off }

    var state: State
    var since: Date? = nil
    /// People in the call, you not counted; those at its door; those on the room's own link instead.
    var people = 0
    var waiting = 0
    var direct = 0
    var link: String? = nil
    var meetingID: String? = nil
    /// The account that hosts it, where the app already knows it.
    var account: String? = nil
    /// Only where the call software gave a limit.
    var endsAt: Date? = nil
    /// Why it is off.
    var why: String? = nil
    /// The press at the foot while it is off.
    var again: String? = nil
    var linkCopied = false
    var idCopied = false

    /// The row of the bar\u{2019}s More menu, and the name of the mark beside the room\u{2019}s name.
    static let menuTitle = "Zoom call"

    var title: String {
        switch state {
        case .starting: return "Zoom call is starting\u{2026}"
        case .on: return "Zoom call is on"
        case .reconnecting: return "Zoom call is reconnecting\u{2026}"
        case .off: return "Zoom call is off"
        }
    }

    var peopleWords: String { people == 0 ? "No participants yet" : RoomsWords.count(people, "participant") }
    var waitingWords: String? { waiting == 0 ? nil : "\(waiting) waiting" }
    var directWords: String? { direct == 0 ? nil : "\(direct) on the room link" }
    var isUp: Bool { state == .on || state == .reconnecting }

    /// The link as it is read: no scheme, no passcode, and no number where the ID\u{2019}s row has it. The press
    /// copies all of it.
    var shortLink: String? {
        link.map { full in
            var short = full.components(separatedBy: "?")[0]
            if let scheme = short.range(of: "://") { short = String(short[scheme.upperBound...]) }
            let parts = short.components(separatedBy: "/")
            if parts.count > 2, let number = parts.last, !number.isEmpty, number.allSatisfy(\.isNumber) {
                short = parts.dropLast().joined(separator: "/") + "/\u{2026}"
            }
            return short
        }
    }

    /// The card's top lines: what it is, then how long, time left and the account, or why it is off.
    func header(now: Date) -> [String] {
        var lines = [title]
        if isUp {
            if let since { lines.append(Self.forWords(now.timeIntervalSince(since))) }
            if let endsAt, endsAt > now {
                let time = RoomCallWarning.time(endsAt.timeIntervalSince(now))
                lines.append(time.prefix(1).uppercased() + time.dropFirst() + " left")
            }
            if let account { lines.append("Hosted by \(account)") }
        } else if state == .off, let why {
            // The room being open is plain: its card is up in it.
            lines += Self.wrapped(why.replacingOccurrences(of: " The room is still open.", with: ""))
        }
        return lines
    }

    static func forWords(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(seconds, 0) / 60)
        if minutes == 0 { return "Just started" }
        if minutes < 60 { return "For \(RoomsWords.count(minutes, "minute"))" }
        let hours = RoomsWords.count(minutes / 60, "hour")
        return minutes % 60 == 0 ? "For \(hours)" : "For \(hours) \(RoomsWords.count(minutes % 60, "minute"))"
    }

    /// A card's header lines do not wrap by themselves.
    static func wrapped(_ text: String, at width: Int = 42) -> [String] {
        var lines: [String] = []
        for word in text.split(separator: " ") {
            if let last = lines.last, last.count + 1 + word.count <= width {
                lines[lines.count - 1] = last + " " + word
            } else {
                lines.append(String(word))
            }
        }
        return lines
    }
}
