//
//  RoomChatReplies.swift
//  Greenroom Rooms
//
//  The one owner of what a line of the room's chat is elsewhere: the call message it is, and the line it answers.
//  A call message has its own id, a file its transfer's, a direct guest's or helper's line the id of the echo it
//  made in the call. An answer is made from its line, and what a line answers is found among every line, pictures
//  and videos too. Nothing private is quoted outside its own conversation. Foundation only.
//

import Foundation

enum RoomChatReplies {
    /// What a quote of a line says: its words, or what its file is.
    static func snippet(_ line: RoomChatLine) -> String {
        ChatReplyRules.snippet(line.file.map { line.text.isEmpty ? RoomChatRules.fileWords($0) : line.text } ?? line.text)
    }

    /// Who a quote names here.
    static func who(_ line: RoomChatLine) -> String { line.mine ? "You" : line.name }

    static func quote(_ line: RoomChatLine) -> String { "\(who(line)): \(snippet(line))" }

    /// Answering `line`, as the call takes it. `myName` is yours in the call.
    static func answered(_ line: RoomChatLine, myName: String) -> ChatReplyRules.Answered {
        ChatReplyRules.Answered(callID: line.callID, threadID: line.threadID, name: line.mine ? myName : line.name,
                                snippet: snippet(line), open: RoomOpenChat.isOpen(line), partner: zoomID(line.partner))
    }

    static func zoomID(_ partner: String?) -> UInt32 {
        guard let partner, partner.hasPrefix("zoom:") else { return 0 }
        return UInt32(partner.dropFirst("zoom:".count)) ?? 0
    }

    /// Whether `answer` may show what `line` said: everyone saw it, or both are of the same private conversation.
    static func mayShow(_ line: RoomChatLine, in answer: RoomChatLine) -> Bool {
        RoomOpenChat.isOpen(line) || (!RoomOpenChat.isOpen(answer) && line.partner != nil && line.partner == answer.partner)
    }

    /// The newest line that said this, among those for everyone and, with `partner`, that private conversation.
    /// For an answer that only names what it answers (a guest's page).
    static func find(name: String, text: String, in lines: [RoomChatLine], partner: String? = nil) -> RoomChatLine? {
        lines.last { line in
            guard RoomOpenChat.isOpen(line) || (partner != nil && line.partner == partner),
                  line.name == name || (line.mine && (name == "You" || name == "Host")) else { return false }
            var said = [line.text]
            if let file = line.file {
                let words = RoomChatRules.fileWords(file)
                said += [words, file.name, words == "Picture" ? "a picture" : words == "Video" ? "a video" : "a file"]
            }
            return said.contains { words in
                // A guest's page cuts at 120.
                ChatReplyRules.matches(text, words) || (text.count >= 80 && words.hasPrefix(text))
            }
        }
    }
}

/// What went into the call for a line that is shown as something else: a direct guest's, a helper's, a file's words.
struct RoomChatEchoes {
    private var waiting: [(body: String, line: String)] = []
    /// The call message an echo was, to the line it stands for.
    private var lineOf: [String: String] = [:]
    /// And the other way.
    private var callOf: [String: (id: String, thread: String?)] = [:]

    /// `body` is about to go into the call for `line`; it may be tried more than one way.
    mutating func expect(_ body: String, for line: String) {
        waiting.append((body, line))
        if waiting.count > 200 { waiting.removeFirst(waiting.count - 200) }
    }

    /// The call's lines, as they are: your own that are an echo give their line its call message.
    mutating func follow(_ call: [RoomChatLine]) {
        guard !waiting.isEmpty else { return }
        for said in call where said.mine {
            guard let id = said.callID, lineOf[id] == nil,
                  let found = waiting.first(where: { $0.body == said.callBody }) else { continue }
            lineOf[id] = found.line
            callOf[found.line] = callOf[found.line] ?? (id, said.threadID)
            waiting.removeAll { $0.line == found.line }
        }
    }

    /// Every line gets its call message, and what it answers: the line, and the words over it.
    func resolve(_ lines: inout [RoomChatLine]) {
        for i in lines.indices where lines[i].callID == nil {
            guard let call = callOf[lines[i].id] else { continue }
            lines[i].callID = call.id
            lines[i].threadID = call.thread
        }
        var byCall: [String: Int] = [:]
        var byLine: [String: Int] = [:]
        for (i, line) in lines.enumerated() {
            byLine[line.id] = i
            if let id = line.callID { byCall[id] = i }
        }
        for i in lines.indices {
            let line = lines[i]
            var found: RoomChatLine? = nil
            if let answered = line.answersCall {
                found = (byCall[answered] ?? lineOf[answered].flatMap { byLine[$0] }).map { lines[$0] }
            } else if let quote = line.quote, let cut = quote.range(of: ": ") {
                found = RoomChatReplies.find(name: String(quote[..<cut.lowerBound]), text: String(quote[cut.upperBound...]),
                                             in: Array(lines[..<i]), partner: line.partner)
            }
            guard let found, found.id != line.id, RoomChatReplies.mayShow(found, in: line) else { continue }
            lines[i].answersID = found.id
            lines[i].quote = RoomChatReplies.quote(found)
        }
    }
}

enum RoomChatLineButton: Hashable {
    case reply, ask, takeOff, putBack

    /// Behind the three dots, not a button of its own.
    var isInMore: Bool { self == .takeOff || self == .putBack }
    var icon: String {
        switch self {
        case .reply: "arrowshape.turn.up.left"
        case .ask: "questionmark.bubble"
        case .takeOff: VisibilitySymbol.everyoneSees(false).symbol!
        case .putBack: VisibilitySymbol.everyoneSees(true).symbol!
        }
    }
    func words(_ line: RoomChatLine) -> String {
        switch self {
        case .reply: "Reply to \(line.name)"
        case .ask: "Make it a question"
        case .takeOff: "Take off the audience screen"
        case .putBack: "Show on the audience screen"
        }
    }
}

/// A quote\u{2019}s two halves, from "Maya: Can you see them?".
struct RoomChatQuoted: Equatable {
    var name: String?
    var words: String

    init(name: String?, words: String) { (self.name, self.words) = (name, words) }

    init(_ quote: String) {
        if let cut = quote.range(of: ": "), cut.lowerBound != quote.startIndex {
            self.init(name: String(quote[..<cut.lowerBound]), words: String(quote[cut.upperBound...]))
        } else {
            self.init(name: nil, words: quote)
        }
    }

    var spoken: String {
        guard let name else { return "Reply to: \(words)" }
        return "Reply to \(name == "You" ? "you" : name), who said: \(words)"
    }
}

/// One line and the audience screen: there now, or taken off by the host.
enum RoomChatOnScreen: Equatable { case shown, takenOff }

/// The audience screen\u{2019}s chat, as the conversation says it.
struct RoomChatScreen: Equatable {
    var shown: Set<String> = []
    var removed: Set<String> = []

    /// nil: an older line that no longer fits, or one that never goes up.
    func state(_ id: String) -> RoomChatOnScreen? {
        removed.contains(id) ? .takenOff : shown.contains(id) ? .shown : nil
    }

    static let words = "Everyone chat is on the audience screen"
    static let takenOffWords = "Not on the audience screen"
}
