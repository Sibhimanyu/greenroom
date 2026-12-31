//
//  RoomChatRules.swift
//  Greenroom Rooms
//
//  The room's chat as plain values and decisions: how messages group, what is unread, what a new one says in the
//  pill, where a message may go, and where the chat's own window sits. A private message is never sent to everyone:
//  when it cannot go privately it does not go. Foundation only.
//

import Combine
import CoreGraphics
import Foundation

struct RoomChatFile: Equatable {
    enum State: Equatable {
        /// A guest's file, waiting to be saved or passed over.
        case offered
        case busy(percent: Int)
        case saved(URL)
        case sent
        case failed(String)
    }
    var name: String
    var size: String
    var state: State
    /// Set for a file whose bytes are known: what it is, a still of it, and where its bytes are (`local` for
    /// Everyone's, `data` for a private one).
    var media: RoomChatMedia? = nil
    var poster: CGImage? = nil
    var local: URL? = nil
    var data: Data? = nil

    /// The still by identity and the bytes by their count: the room is compared often.
    static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.size == b.size && a.state == b.state && a.media == b.media && a.poster === b.poster
            && a.local == b.local && a.data?.count == b.data?.count
    }
}

/// Someone a message can be written to.
struct RoomChatPerson: Identifiable, Equatable {
    /// `RoomPerson.id`: "zoom:\u{2026}", "direct:\u{2026}", "crew:\u{2026}".
    var id: String
    var name: String
    /// The quiet second word: "Participant", "Moderator", "Operator".
    var role: String = ""
    /// A presenter: the conversation is the Moderators' and Operators' too.
    var shared = false
    /// Of the team (`RoomPerson.tier`), listed after the participants.
    var team = false; var face: RoomFace? = nil
}

/// What the box's next message answers.
struct RoomChatReply: Equatable {
    var id: String
    var name: String
    var snippet: String
    /// Taken from the line when Reply is pressed, for one that is gone by Send.
    var answered: ChatReplyRules.Answered? = nil
}

/// A file chosen, dropped or pasted, waiting over the box to go with Send. A pasted one is only in memory.
struct RoomChatPending: Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var kind: RoomChatMediaKind
    var bytes: Int
    var url: URL? = nil
    var data: Data? = nil
    var poster: CGImage? = nil
    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.poster === b.poster }
}

/// The words being typed. One for the card and the chat's own window, so it moves between them.
final class RoomChatDraft: ObservableObject, Equatable {
    @Published var text = ""
    /// What goes with them, up to `RoomChatMediaRules.atOnce`.
    @Published var files: [RoomChatPending] = []
    static func == (a: RoomChatDraft, b: RoomChatDraft) -> Bool { a === b }
}

/// One person you have a private conversation with, as its chip says it.
struct RoomChatConversation: Identifiable, Equatable {
    var person: RoomChatPerson
    var unread = 0
    var id: String { person.id }
}

/// The chat beside what is in `RoomModel.chat`.
struct RoomChatPanel: Equatable {
    /// In every conversation together.
    var unread = 0
    /// "Maya: Can you see my slides?", for a few seconds after it comes.
    var preview: String? = nil
    /// The open conversation, and who the box writes to: nil is everyone.
    var to: RoomChatPerson? = nil
    /// Who can be written to now.
    var people: [RoomChatPerson] = []
    /// The private ones, newest first.
    var conversations: [RoomChatConversation] = []
    var unreadEveryone = 0
    /// The conversation `preview` is from: nil is everyone.
    var previewWith: String? = nil
    var replyingTo: RoomChatReply? = nil
    /// Chat is in its own window.
    var isOut = false
    /// The account lets files be sent.
    var sendsFiles = false
    /// Why the last message or file did not go.
    var problem: String? = nil
    var draft = RoomChatDraft()
}

/// Messages of one person in a row.
struct RoomChatGroup: Identifiable, Equatable {
    var id: String { lines[0].id }
    var lines: [RoomChatLine]
    var name: String { lines[0].name }
    var mine: Bool { lines[0].mine }
    var privateWith: String? { lines[0].privateWith }
    var quiet: Bool { lines[0].quiet }
    var at: Date? { lines[0].at }

    /// "Maya", "You, to Maya only", "Maya, to you only"; the app's own lines carry its name.
    var heading: String {
        if quiet { return privateWith.map { "\(name), to \($0) only" } ?? name }
        guard let other = privateWith else { return mine ? "You" : name }
        return mine ? "You, to \(other) only" : "\(name), to you only"
    }
}

enum RoomChatRules {
    /// Oldest first, the given order kept where the times are the same. Done on every beat, so only places are
    /// moved about while sorting: two hours of a busy room is a thousand lines.
    static func inOrder(_ lines: [RoomChatLine]) -> [RoomChatLine] {
        let at = lines.map { $0.at ?? .distantPast }
        return at.indices.sorted { (at[$0], $0) < (at[$1], $1) }.map { lines[$0] }
    }

    /// The page asked to mark the chat read. With the room folded or minimised it can't be seen, unless the chat is
    /// in its own window.
    static func canBeRead(popped: Bool, roomHidden: Bool) -> Bool { popped || !roomHidden }

    /// What a line can be pressed for, under the pointer, the keyboard and VoiceOver alike. A line that looks like a
    /// question is not asked here: it offers that in words.
    static func lineButtons(_ line: RoomChatLine, screen: RoomChatOnScreen? = nil) -> [RoomChatLineButton] {
        guard !line.quiet else { return [] }
        var buttons: [RoomChatLineButton] = line.canReply ? [.reply] : []
        if line.canAsk && !looksLikeQuestion(line.text) { buttons.append(.ask) }
        if let screen { buttons.append(screen == .shown ? .takeOff : .putBack) }
        return buttons
    }

    /// A plain rule for English, on this Mac, no model: it ends in a question mark, or starts with a question word
    /// and has at least three words. It only decides what is offered: the host presses.
    static func looksLikeQuestion(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace)
        if let end = words.last?.last, end == "?" || end == "\u{FF1F}" { return true }
        guard words.count >= 3, let first = words.first else { return false }
        // "What's" is "what"; "isn't" is "is".
        var word = first.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").trimmingCharacters(in: CharacterSet.letters.inverted)
        if word.hasSuffix("n't") { word = word == "won't" ? "will" : word == "can't" ? "can" : String(word.dropLast(3)) }
        return questionWords.contains(String(word.prefix { $0 != "'" }))
    }

    private static let questionWords: Set<String> = [
        "who", "whom", "whose", "what", "when", "where", "why", "which", "how", "is", "are", "am", "was", "were", "do",
        "does", "did", "can", "could", "will", "would", "shall", "should", "may", "might", "has", "have", "had",
    ]

    /// A line for everyone that the call did not take is still kept here when there is nobody it failed to reach:
    /// you are alone, or there is no call and the direct guests get it from the room itself.
    static func keepsOwnLine(alone: Bool, callThere: Bool, directGuests: Int) -> Bool {
        alone || (!callThere && directGuests > 0)
    }

    static let noOneWords = "No one is here yet."
    /// How long a new message is said in the pill before only the count is left.
    static let previewSeconds: TimeInterval = 5

    /// A gap longer than this starts a new group.
    static let groupGap: TimeInterval = 5 * 60

    static func groups(_ lines: [RoomChatLine]) -> [RoomChatGroup] {
        var out: [RoomChatGroup] = []
        for line in lines {
            if let last = out.last?.lines.last, last.name == line.name, last.mine == line.mine,
               last.privateWith == line.privateWith, last.quiet == line.quiet,
               (line.at ?? .distantPast).timeIntervalSince(last.at ?? .distantPast) <= groupGap {
                out[out.count - 1].lines.append(line)
            } else {
                out.append(RoomChatGroup(lines: [line]))
            }
        }
        return out
    }

    /// Other people's messages after the last one read. An unknown mark (never read, or it has gone) counts them all.
    static func unread(_ lines: [RoomChatLine], readID: String?) -> [RoomChatLine] {
        let after = readID.flatMap { id in lines.lastIndex { $0.id == id } }.map { lines.suffix(from: $0 + 1) }
        return (after.map(Array.init) ?? lines).filter { !$0.mine && !$0.quiet }
    }

    /// "Maya" of "Maya Raman"; a short name such as "Li Wen" stays whole.
    static func firstName(_ name: String) -> String {
        let words = name.split(separator: " ")
        // "Guest 6" is a whole name.
        guard name.count > 6, words.count > 1, words[1].first?.isLetter == true else { return name }
        return String(words[0])
    }

    /// "Today, 10:02", over the first message.
    static func dayWords(_ date: Date, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "Today, \(time)" }
        if calendar.isDateInYesterday(date) { return "Yesterday, \(time)" }
        return "\(date.formatted(.dateTime.day().month())), \(time)"
    }

    static func preview(_ line: RoomChatLine) -> String {
        let who = line.privateWith == nil ? line.name : "\(line.name), to you"
        if let file = line.file {
            guard let kind = file.media?.kind, kind != .file else { return "\(who) sent \(file.name)" }
            return RoomChatMediaRules.said(who, kind)
        }
        return "\(who): \(line.text.replacingOccurrences(of: "\n", with: " "))"
    }

    /// Up to six emoji and nothing else are shown larger.
    static func isEmojiOnly(_ text: String) -> Bool {
        let marks = text.filter { !$0.isWhitespace }
        return !marks.isEmpty && marks.count <= 6 && marks.allSatisfy { character in
            guard let first = character.unicodeScalars.first else { return false }
            return first.properties.isEmojiPresentation
                || (first.properties.isEmoji && character.unicodeScalars.count > 1)
        }
    }

    private static let linkFinder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    /// Each message is searched once, not on every draw.
    private static let linkedTexts: NSCache<NSString, LinkedText> = {
        let cache = NSCache<NSString, LinkedText>()
        cache.countLimit = 400
        return cache
    }()
    private final class LinkedText {
        let text: AttributedString
        init(_ text: AttributedString) { self.text = text }
    }

    /// Web and mail addresses become links. Nothing else a guest writes can be opened.
    static func linked(_ text: String) -> AttributedString {
        if let kept = linkedTexts.object(forKey: text as NSString) { return kept.text }
        var out = AttributedString(text)
        defer { linkedTexts.setObject(LinkedText(out), forKey: text as NSString) }
        guard let finder = linkFinder else { return out }
        for match in finder.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? ""),
                  let range = Range(match.range, in: text), let marked = Range(range, in: out) else { continue }
            out[marked].link = url
        }
        return out
    }

    // MARK: Where a message goes

    enum Route: Equatable {
        case everyone
        case only(RoomChatPerson)
        case refused(String)
    }

    static func leftWords(_ name: String) -> String { "Not sent. \(name) has left." }
    static func refusedWords(_ name: String) -> String { "Not sent. \(name) can\u{2019}t get private messages. Write to everyone." }
    static let notSentWords = "Not sent. Try again."
    /// The paperclip, a drop and a paste share this: only where a file can go just now.
    static func takesFiles(_ panel: RoomChatPanel) -> Bool { panel.sendsFiles && !hasLeft(panel) }

    /// A picture or video in words, for a quote; a file by its name.
    static func fileWords(_ file: RoomChatFile) -> String {
        switch file.media?.kind {
        case .picture: return "Picture"
        case .video: return "Video"
        default: return file.name
        }
    }

    /// The line for a screen that must not draw what was sent: "Sent a picture" and the words with it.
    static func said(_ line: RoomChatLine) -> RoomChatLine {
        guard let kind = line.file?.media?.kind, kind != .file else { return line }
        var line = line
        let sent = kind == .picture ? "Sent a picture" : "Sent a video"
        line.text = line.text.isEmpty ? sent : "\(sent): \(line.text)"
        line.file = nil
        return line
    }

    /// As the audience screen has it: said, and a picture or video with its still drawn. Before `RoomOpenChat.lines`
    /// has had its say: it decides which of these may be shown.
    static func onScreen(_ line: RoomChatLine) -> RoomChatLine {
        var out = said(line)
        if let kind = line.file?.media?.kind, kind != .file, let poster = line.file?.poster {
            out.picture = RoomChatPicture(image: poster, words: line.text)
        }
        return out
    }

    /// `to` is what the box says. A private one goes only to that person, still here under that name.
    static func route(to: RoomChatPerson?, present: [RoomChatPerson]) -> Route {
        guard let to else { return .everyone }
        return present.contains { $0.id == to.id && $0.name == to.name } ? .only(to) : .refused(leftWords(to.name))
    }

    // MARK: Conversations

    static func isPrivate(_ line: RoomChatLine) -> Bool { line.partner != nil || line.privateWith != nil }

    /// What one conversation holds. Everyone (nil): what is known to have gone to everyone, and the app\u{2019}s own quiet
    /// lines, never a private one. A person: what you and they wrote to each other.
    static func lines(_ all: [RoomChatLine], with partner: String?) -> [RoomChatLine] {
        if let partner { return all.filter { $0.partner == partner } }
        return all.filter { !isPrivate($0) && ($0.toEveryone || $0.quiet) }
    }

    /// Who you have a private conversation with, newest first; one just opened and still empty comes before them.
    static func partners(_ all: [RoomChatLine], open: String?) -> [String] {
        var seen: Set<String> = []
        var out = all.reversed().compactMap(\.partner).filter { seen.insert($0).inserted }
        if let open, !seen.contains(open) { out.insert(open, at: 0) }
        return out
    }

    /// The list of who to write to, under its two names: participants first. `heading` is on each group's first row.
    static func menu(_ people: [RoomChatPerson]) -> [(person: RoomChatPerson, heading: String?)] {
        [(false, "Participants"), (true, "Team")].flatMap { team, title in
            people.filter { $0.team == team }.enumerated().map { ($0.element, $0.offset == 0 ? title : nil) }
        }
    }

    static func leftBoxWords(_ name: String) -> String { "\(name) has left" }
    /// The open conversation is with somebody who can\u{2019}t be written to just now.
    static func hasLeft(_ panel: RoomChatPanel) -> Bool {
        panel.to.map { to in !panel.people.contains { $0.id == to.id && $0.name == to.name } } ?? false
    }
    static func boxWords(_ to: RoomChatPerson?) -> String { "Message \(to.map { firstName($0.name) } ?? "everyone")" }
    static func onlyYouWords(_ name: String) -> String { "Only you and \(firstName(name)) see this." }
    /// Under a presenter's conversation.
    static let teamWords = "You, Moderators and Operators see this."
}

/// The people the chat can name. One person is one id; the same id coming back under another name is somebody else,
/// and a name changed while they stay is followed.
struct RoomChatKnown: Equatable {
    private(set) var people: [String: RoomChatPerson] = [:]
    private var there: Set<String> = []

    mutating func follow(present: [RoomChatPerson]) {
        var now: Set<String> = []
        for person in present {
            if let had = people[person.id], had.name != person.name, !there.contains(person.id) { continue }
            people[person.id] = person
            now.insert(person.id)
        }
        there = now
    }

    /// Somebody a line names who left before they were seen here.
    mutating func meet(_ person: RoomChatPerson) {
        if people[person.id] == nil { people[person.id] = person }
    }
}

/// Which conversation is open, and what each keeps while another is: the words half typed, what they answer, why the
/// last one did not go, and how far it is read. The words in the box never go with you into another conversation.
struct RoomChatBook {
    private struct Held {
        var draft = ""
        var replyingTo: RoomChatReply? = nil
        var problem: String? = nil
        var readID: String? = nil
    }
    /// nil is everyone.
    private(set) var open: String? = nil
    private var held: [String: Held] = [:]

    private func key(_ partner: String?) -> String { partner ?? "" }
    var replyingTo: RoomChatReply? {
        get { held[key(open)]?.replyingTo }
        set { held[key(open), default: Held()].replyingTo = newValue }
    }
    var problem: String? {
        get { held[key(open)]?.problem }
        set { held[key(open), default: Held()].problem = newValue }
    }
    func readID(_ partner: String?) -> String? { held[key(partner)]?.readID }
    mutating func read(_ partner: String?, upTo id: String) { held[key(partner), default: Held()].readID = id }

    mutating func go(to partner: String?, box: inout String) {
        guard partner != open else { return }
        held[key(open), default: Held()].draft = box
        held[key(open)]?.problem = nil
        open = partner
        box = held[key(partner)]?.draft ?? ""
    }

    /// A private message that did not go after all: its words go back in that person\u{2019}s box, and it is said there, and
    /// here too with their name.
    mutating func returned(_ text: String, to partner: String, why: String, name: String, box: inout String) {
        func back(_ draft: String) -> String { draft.isEmpty ? text : "\(text) \(draft)" }
        if open == partner {
            box = back(box)
        } else {
            held[key(partner), default: Held()].draft = back(held[key(partner)]?.draft ?? "")
            problem = "\(name): \(why)"
        }
        held[key(partner), default: Held()].problem = why
    }
}

/// Where the chat's own window opens: as it was left on that display, else by its right edge.
enum RoomChatPlacement {
    static let size = CGSize(width: 370, height: 640)
    static let smallest = CGSize(width: 300, height: 360)
    static let margin: CGFloat = 24

    /// `saved` is x, y, width, height, the place as a share of the screen.
    static func frame(saved: [Double]?, screen: CGRect, size: CGSize = size, smallest: CGSize = smallest) -> CGRect {
        var frame = CGRect(x: screen.maxX - size.width - margin, y: screen.midY - size.height / 2,
                           width: size.width, height: size.height)
        if let saved, saved.count == 4 {
            frame = CGRect(x: screen.minX + saved[0] * screen.width, y: screen.minY + saved[1] * screen.height,
                           width: saved[2], height: saved[3])
        }
        frame.size.width = min(max(frame.width, smallest.width), screen.width)
        frame.size.height = min(max(frame.height, smallest.height), screen.height)
        frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - frame.height)
        return frame
    }

    /// A window that fits its page: as tall as that, within the screen and its own smallest, the top left where
    /// it was.
    static func fitted(_ frame: CGRect, height: CGFloat, screen: CGRect, smallest: CGSize) -> CGRect {
        var fitted = frame
        fitted.size.height = min(max(height, smallest.height), screen.height)
        fitted.origin.y = min(max(frame.maxY - fitted.height, screen.minY), screen.maxY - fitted.height)
        return fitted
    }

    /// A window asked for again stays where it is while its top can be reached; else it is moved onto the first
    /// screen. nil: leave it.
    static func brought(_ frame: CGRect, screens: [CGRect]) -> CGRect? {
        let top = CGRect(x: frame.minX, y: frame.maxY - 58, width: frame.width, height: 58)
        if screens.contains(where: { let seen = $0.intersection(top); return seen.width >= 120 && seen.height >= 29 }) {
            return nil
        }
        guard let screen = screens.first else { return nil }
        var moved = frame
        moved.size.width = min(frame.width, screen.width)
        moved.size.height = min(frame.height, screen.height)
        moved.origin.x = min(max(frame.minX, screen.minX), screen.maxX - moved.width)
        moved.origin.y = min(max(frame.minY, screen.minY), screen.maxY - moved.height)
        return moved
    }

    static func saved(_ frame: CGRect, screen: CGRect) -> [Double] {
        [Double((frame.minX - screen.minX) / max(screen.width, 1)), Double((frame.minY - screen.minY) / max(screen.height, 1)),
         Double(frame.width), Double(frame.height)]
    }
}
