//
//  ChatReplyRules.swift
//  Greenroom
//
//  Answering a line of the call's chat: what is put into the call, and what a line that comes out of it answers.
//  A private message's words are never quoted to anyone but the person they are with.
//  Foundation only; the tests compile this file as it is.
//

import Foundation

enum ChatReplyRules {

    /// Said above an answer to something nobody here ever saw, or that may not be quoted.
    static let earlier = "Replying to an earlier message"

    /// The line being answered, taken from the line itself when Reply is pressed.
    struct Answered: Equatable {
        /// The call message it is; nil when it never was one.
        var callID: String? = nil
        /// Set when it is itself an answer: the thread it is in.
        var threadID: String? = nil
        /// Its sender as the others in the call know them, never "You".
        var name: String
        var snippet: String
        /// Known to have gone to everyone.
        var open: Bool
        /// The other person of its private conversation.
        var partner: UInt32 = 0
    }

    /// One way of putting an answer into the call.
    struct Attempt: Equatable {
        var body: String
        var threadID: String?
        /// The quoted first line ends here, in UTF-16 units, as the SDK's positions count. The newline is left out,
        /// so it is right whether or not Zoom counts the last position.
        var quoteEnd: Int?
    }

    static func snippet(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count <= 80 ? flat : String(flat.prefix(79)) + "\u{2026}"
    }

    /// Whether these words may go along to `receiver` (0 is everyone).
    static func mayQuote(_ answered: Answered, to receiver: UInt32) -> Bool {
        answered.open || (receiver != 0 && answered.partner == receiver)
    }

    /// What to try, best first. Empty: it must not be sent, since its answer would quote something private.
    /// The thread alone for a message of the call, and the words as typed. The quoted first line goes too when the
    /// thread alone would name the wrong message (an answer to an answer), and by itself when there is no thread or
    /// the thread is refused.
    static func attempts(_ words: String, answering: Answered?, to receiver: UInt32) -> [Attempt] {
        guard let answering else { return [Attempt(body: words, threadID: nil, quoteEnd: nil)] }
        guard mayQuote(answering, to: receiver) else { return [] }
        let line = "\(answering.name): \(snippet(answering.snippet))"
        let quoted = Attempt(body: line + "\n" + words, threadID: nil, quoteEnd: line.utf16.count)
        guard let call = answering.callID, !call.isEmpty else { return [quoted] }
        if let root = answering.threadID, !root.isEmpty, root != call {
            return [Attempt(body: quoted.body, threadID: root, quoteEnd: quoted.quoteEnd), quoted]
        }
        return [Attempt(body: words, threadID: call, quoteEnd: nil), quoted]
    }

    /// The first attempt the call takes. nil: none went.
    static func send(_ attempts: [Attempt], via: (Attempt) -> Bool) -> Attempt? { attempts.first(where: via) }

    /// A message of the call, as far as answering it goes. Files too.
    struct Known: Equatable {
        var id: String
        /// The sender's name in the call, your own included.
        var name: String
        /// What a quote of it may say: its words, or a file's name and "Picture".
        var says: [String]
        var threadID: String? = nil
        var open: Bool
        var partner: UInt32 = 0
        var mine: Bool = false
        var isFile: Bool = false

        var answered: Answered {
            Answered(callID: id, threadID: threadID, name: name, snippet: ChatReplyRules.snippet(says.first ?? ""),
                     open: open, partner: partner)
        }
    }

    struct Read: Equatable {
        /// What the sender wrote, without the quoted line.
        var words: String
        var answered: Known? = nil
        /// It answers something that can't be shown.
        var earlier = false
    }

    /// What a message out of the call answers. `message` is itself; `known` is what came before, oldest first.
    static func read(_ content: String, of message: Known, known: [Known]) -> Read {
        let thread = message.threadID
        let cut = content.firstIndex(of: "\n")
        let first = cut.map { String(content[..<$0]) }
        let rest = cut.map { String(content[content.index(after: $0)...]) } ?? content
        // Nothing private is shown to have been said to everyone.
        func allowed(_ one: Known) -> Bool { one.open || (!message.open && one.partner == message.partner) }
        let root = thread.flatMap { id in known.last { $0.id == id } }
        var out = Read(words: content)
        if first == earlier {
            out.words = rest
            out.answered = root
        } else if let first, thread != nil || message.mine {
            let matching = known.filter { allowed($0) && says($0, first) }
            let inThread = matching.last { thread != nil && ($0.id == thread || $0.threadID == thread) }
            if let found = inThread ?? matching.last {
                out.words = rest
                out.answered = found
            }
        }
        if out.answered == nil && thread != nil { out.answered = root }
        if let found = out.answered, !allowed(found) { out.answered = nil }
        out.earlier = out.answered == nil && (thread != nil || first == earlier)
        return out
    }

    /// Whether `line` is the quoted line of `one`.
    private static func says(_ one: Known, _ line: String) -> Bool {
        // A direct guest's or helper's line went into the call with their name already in front.
        if one.says.contains(where: { snippet($0) == line }) && line.contains(": ") { return true }
        guard line.hasPrefix(one.name + ": ") else { return false }
        return one.says.contains { matches(String(line.dropFirst(one.name.count + 2)), $0) }
    }

    /// A quoted snippet, cut short or not, against what was said.
    static func matches(_ quoted: String, _ said: String) -> Bool {
        let said = said.replacingOccurrences(of: "\n", with: " ")
        var quoted = quoted
        if quoted.hasSuffix("\u{2026}") {
            quoted.removeLast()
            return !quoted.isEmpty && said.hasPrefix(quoted)
        }
        return !quoted.isEmpty && said == quoted
    }
}
