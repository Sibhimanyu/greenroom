//
//  StageChatRules.swift
//  Greenroom Rooms
//
//  The chat with a presenter whose screen is shared (plans/rooms/briefs/day-27-host-chat.md): its words on the
//  `control` channel, what a line may hold, and who is in which place. Only a room says `chat` in its `caps`, so
//  outside a room no page offers it and nothing here is heard. Foundation only.
//

import Foundation

/// Who wrote a line that goes from the Mac to the presenter. Said by the Mac, never by the message that asked.
struct StageChatWriter: Equatable {
    enum Role: String, Codable { case host, moderator, operatorRole = "operator" }
    var name: String
    var role: Role
}

/// One line as `chat-log` carries it.
struct StageChatEntry: Equatable {
    var id: String
    /// The presenter's own.
    var mine: Bool
    var text: String
    var at: Date
    /// Who wrote a line that is not theirs.
    var from: StageChatWriter?
    /// "picture" or "video": the line held one. The file itself is never kept, so it is never in here.
    var gone: String? = nil
}

/// What happens on a page\u{2019}s `files` channel: pictures and videos of the chat (`RoomPresenterFiles`).
enum StageFileEvent {
    case frame(Data, binary: Bool)
    /// The channel closed, or the connection went.
    case gone
}

/// What a page says about the chat.
enum StageChatWord: Equatable {
    /// `page`: a random id the page keeps for its tab, so a reload is known.
    case can(Bool, page: String? = nil)
    case said(id: String, text: String)
    case ack(id: String)
}

/// A presenter who can be written to now. `seat` stays the same through a reload, and is new for somebody else.
struct StageChatter: Equatable {
    var slot: Int
    var seat: String
    var name: String
}

/// One presenter's conversation as a Moderator's or Operator's page is told it, in the room's snapshot.
struct RoomPresenterTalk: Codable, Equatable {
    struct Line: Codable, Equatable {
        var id: String
        /// "presenter", "host" or the helper's seat id, so a page knows its own.
        var by: String
        var name: String
        /// Nil for the presenter's own.
        var role: StageChatWriter.Role?
        var text: String
        /// Milliseconds since 1970.
        var at: Int
        var file: CoHostRules.WebRoom.FileRef? = nil
    }
    /// "present:<seat>". What a helper writes to.
    var id: String
    var name: String
    var lines: [Line]
    /// Their page can take a picture or video.
    var files: Bool? = nil
}

enum StageChatRules {
    /// Counted as the page counts (UTF-16).
    static let maxText = 2000
    static let maxID = 80
    static let logLines = 50
    /// A data channel message has a limit of its own; the oldest lines of a long log are left out.
    static let logBytes = 200_000
    static let ackWait: TimeInterval = 5

    /// The words as they are kept and sent, or nil when there are none or too many.
    static func text(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.utf16.count > maxText ? nil : text
    }

    /// `chat-can`, `chat` and `chat-ack` from a page.
    static func parse(_ obj: [String: Any]) -> StageChatWord? {
        func id() -> String? {
            (obj["id"] as? String).flatMap { $0.isEmpty || $0.utf16.count > maxID ? nil : $0 }
        }
        switch obj["type"] as? String {
        case "chat-can":
            let page = (obj["page"] as? String).flatMap { $0.isEmpty || $0.utf16.count > maxID ? nil : $0 }
            return (obj["on"] as? Bool).map { .can($0, page: page) }
        case "chat":
            guard let id = id(), let text = (obj["text"] as? String).flatMap(text) else { return nil }
            return .said(id: id, text: text)
        case "chat-ack":
            // The page's status rides on an ack: every Mac knows the word, and only a room's reads further.
            if let status = obj["status"] as? [String: Any] { return .ack(id: statusMark + statusLine(status)) }
            return id().flatMap { $0.hasPrefix(statusMark) ? nil : .ack(id: $0) }
        default: return nil
        }
    }

    // MARK: How the page's logo card is doing (night-4)

    private static let statusMark = "\u{0}page-status "

    /// The log line a status ack carries, or nil for an ordinary ack.
    static func pageStatus(ack id: String) -> String? {
        id.hasPrefix(statusMark) ? String(id.dropFirst(statusMark.count)) : nil
    }

    /// Only the known fields, each a whole number or a short plain word, 300 characters in all. No free text gets to the log.
    private static func statusLine(_ status: [String: Any]) -> String {
        func word(_ value: Any?) -> String? {
            (value as? String).map { String($0.filter { $0.isASCII && ($0.isLetter || $0.isNumber || " .-".contains($0)) }.prefix(24)) }
        }
        func number(_ value: Any?) -> String? {
            (value as? NSNumber).map { String(Int(min(max($0.doubleValue.isFinite ? $0.doubleValue : 0, 0), 1e9))) }
        }
        var parts: [String] = []
        if status["summary"] as? Bool == true { parts.append("summary") }
        for key in ["phase", "cap", "win"] { if let v = word(status[key]) { parts.append("\(key) \(v)") } }
        for key in ["marks", "screens", "held", "longest", "ms", "worst", "step"] { if let v = number(status[key]) { parts.append("\(key) \(v)") } }
        if let passes = status["passes"] as? [String: Any] {
            let said = passes.keys.sorted().prefix(8).compactMap { key in
                word(key).flatMap { name in number(passes[key]).map { "\(name) \($0)" } }
            }
            if !said.isEmpty { parts.append("passed " + said.joined(separator: " ")) }
        }
        if let browser = word(status["browser"]) { parts.append(browser) }
        return String(parts.joined(separator: ", ").prefix(300))
    }

    private static func json(_ obj: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func fields(id: String, text: String, at: Date, from: StageChatWriter?) -> [String: Any] {
        var out: [String: Any] = ["id": id, "text": text, "at": Int(at.timeIntervalSince1970 * 1000)]
        if let from { out["from"] = ["name": from.name, "role": from.role.rawValue] }
        return out
    }

    static func line(id: String, text: String, at: Date, from: StageChatWriter) -> String {
        var out = fields(id: id, text: text, at: at, from: from)
        out["type"] = "chat"
        return json(out)
    }

    static func ack(id: String) -> String { json(["type": "chat-ack", "id": id]) }

    static func log(_ entries: [StageChatEntry]) -> String {
        var lines = entries.suffix(logLines).map { entry -> [String: Any] in
            var out = fields(id: entry.id, text: entry.text, at: entry.at, from: entry.mine ? nil : entry.from)
            out["mine"] = entry.mine
            if let gone = entry.gone { out["gone"] = gone }
            return out
        }
        while true {
            let words = json(["type": "chat-log", "lines": lines])
            if words.utf8.count <= logBytes || lines.isEmpty { return words }
            lines.removeFirst()
        }
    }
}

/// How many of those status lines reach the log: one a second from a place at most, 200 from it in a room, then one line that
/// says more were left out. The page has a limit of its own, which is not trusted.
struct StageStatusBudget {
    static let gap: TimeInterval = 1
    static let lines = 200
    static let leftOut = "more of these were left out"
    private var said: [Int: (at: TimeInterval, count: Int)] = [:]

    /// What to write for this one, or nil for nothing.
    mutating func take(_ line: String, slot: Int, now: TimeInterval) -> String? {
        let had = said[slot] ?? (at: -Self.gap, count: 0)
        guard had.count <= Self.lines, now - had.at >= Self.gap else { return nil }
        said[slot] = (at: now, count: had.count + 1)
        return had.count == Self.lines ? Self.leftOut : line
    }
}

/// Which conversation each presenter's connection belongs to. A conversation belongs to one tab of one page: only the
/// random id that page says with `chat-can` brings it back, never its place, its name or how soon it came.
struct StageSeats {
    private struct Here {
        var name: String
        /// This connection's own, so a late word from the one before is not taken.
        var link: UUID? = nil
        var key: String? = nil
        var page: String? = nil
    }
    private var here: [Int: Here] = [:]
    private var pages: [String: (key: String, name: String)] = [:]

    func key(_ slot: Int) -> String? { here[slot]?.key }
    func name(_ slot: Int) -> String { here[slot]?.name ?? "" }
    func isLink(_ slot: Int, _ link: UUID) -> Bool { here[slot]?.link == link }

    mutating func joined(_ slot: Int, name: String) { here[slot] = Here(name: name) }

    /// A new connection in that place: nothing is known of it until its page speaks.
    mutating func connected(_ slot: Int) -> UUID {
        let link = UUID()
        here[slot] = Here(name: name(slot), link: link)
        return link
    }

    /// The page in that place says it can chat.
    mutating func chats(_ slot: Int, page: String?) {
        guard var seat = here[slot], seat.key == nil || seat.page != page else { return }
        let kept = page.flatMap { pages[$0] }
        // The same id in a second place at once (a duplicated tab) is somebody else.
        let taken = here.contains { $0.key != slot && kept != nil && $0.value.key == kept?.key }
        seat.key = taken ? UUID().uuidString : kept?.key ?? UUID().uuidString
        seat.page = taken ? nil : page
        if seat.name.isEmpty, !taken { seat.name = kept?.name ?? "" }
        if let page, !taken { pages[page] = (seat.key!, seat.name) }
        here[slot] = seat
    }

    mutating func left(_ slot: Int) { here[slot] = nil }
    /// The host removed them: their conversation is not handed back. Said before `left`.
    mutating func removed(_ slot: Int) {
        if let page = here[slot]?.page { pages[page] = nil }
    }
}
