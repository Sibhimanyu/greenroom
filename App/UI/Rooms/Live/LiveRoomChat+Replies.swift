//
//  LiveRoomChat+Replies.swift
//  Greenroom Rooms
//
//  Answering a line, by every way: the call, a direct guest, a line kept here, and a direct guest's answer passed
//  into the call. What a line is elsewhere is `RoomChatReplies`; what the call is sent is `ChatReplyRules`.
//

import Foundation

extension LiveRoomChat {
    func reply(_ id: String?) {
        book.problem = nil
        guard let id, let line = lines.first(where: { $0.id == id }), line.canReply else {
            book.replyingTo = nil
            return changed()
        }
        // An answer goes where its message went: a private one back to that person only.
        go(to: line.partner)
        book.replyingTo = RoomChatReply(id: id, name: line.name, snippet: RoomChatReplies.snippet(line),
                                        answered: RoomChatReplies.answered(line, myName: source.myName))
        changed()
    }

    /// The line being answered as it is now; as it was when Reply was pressed, once it has gone.
    private func answered(_ reply: RoomChatReply) -> ChatReplyRules.Answered {
        lines.first { $0.id == reply.id }.map { RoomChatReplies.answered($0, myName: source.myName) }
            ?? reply.answered
            ?? ChatReplyRules.Answered(name: reply.name, snippet: reply.snippet, open: false)
    }

    /// As the call takes it. In a private conversation it is that person\u{2019}s, whichever of their places it came by.
    func answered(_ reply: RoomChatReply, to userID: UInt32) -> ChatReplyRules.Answered {
        var one = answered(reply)
        if userID != 0 && book.open != nil && !one.open { one.partner = userID }
        return one
    }

    /// What direct guests see above the answer. They know the host\u{2019}s lines as "Host".
    private func guestQuote(_ reply: RoomChatReply) -> GuestQuote {
        let line = lines.first { $0.id == reply.id }
        let name = line.map { $0.mine ? "Host" : $0.name } ?? (reply.name == "You" ? "Host" : reply.name)
        return GuestQuote(name: name, text: String((line.map(RoomChatReplies.snippet) ?? reply.snippet).prefix(120)))
    }

    /// What goes with a picture or video sent as an answer. Nothing private with one for everyone.
    func fileQuote(_ reply: RoomChatReply) -> RoomChatQuote? {
        let call = answered(reply)
        guard fileTarget != nil || call.open else { return nil }
        let quote = guestQuote(reply)
        return RoomChatQuote(name: quote.name, text: quote.text, call: call)
    }

    /// What a guest\u{2019}s page says it answers, as the call takes it: only something everyone was shown.
    func answered(name: String, text: String) -> ChatReplyRules.Answered? {
        RoomChatReplies.find(name: name, text: text, in: lines).map {
            RoomChatReplies.answered($0, myName: source.myName)
        }
    }

    /// A direct guest\u{2019}s answer becomes an answer in the call, in your name with theirs in front. False: not an
    /// answer, or there is no chat to put it in.
    func passOn(_ message: GuestChatMessage, words: String, trying: (String) -> Void) -> Bool {
        guard !message.isPrivate, let asked = message.answers, source.isThere else { return false }
        let target = answered(name: asked.name, text: asked.text)
        let body = target == nil ? "\(ChatReplyRules.earlier)\n\(words)" : words
        return source.send(body, answering: target, to: 0) { sent in
            trying(sent)
            echoes.expect(sent, for: "direct:\(message.id)")
        }
    }

    func sayToDirect(_ text: String, to row: String, name: String, answering reply: RoomChatReply?) -> Bool {
        guard coordinator.sayPrivatelyToOneLink(text, to: row, name: name, answering: reply.map(guestQuote)) else {
            return false
        }
        var line = RoomChatLine(id: "own:\(UUID().uuidString)", name: "You", text: text)
        line.at = Date()
        line.mine = true
        line.privateWith = name
        line.partner = row
        line.canReply = true
        quote(reply, on: &line)
        ownLines.append(line)
        return true
    }

    private func quote(_ reply: RoomChatReply?, on line: inout RoomChatLine) {
        guard let reply else { return }
        line.answersID = reply.id
        line.quote = "\(reply.name): \(reply.snippet)"
    }

    /// To everyone, whoever the box here is writing to. False when it did not go.
    /// `author`: a helper on the web. The call can only take it from your account, so their name leads the words.
    func sayEveryone(_ text: String, replyingTo reply: RoomChatReply?, by author: String? = nil) -> Bool {
        let target = reply.map(answered)
        // Never a private line\u{2019}s answer to everyone.
        if let target, !target.open { return false }
        let inCall = author.map { "\($0): \(text)" } ?? text
        if source.isThere, source.send(inCall, answering: target, to: 0, trying: { _ in }) {
            // It comes back as a line of the call's chat.
        } else if RoomChatRules.keepsOwnLine(alone: people.isEmpty, callThere: source.isThere,
                                             directGuests: coordinator.oneLinkGuestCount) {
            // Nobody it could fail to reach: it is kept here, and shown on a screen that has the chat.
            var line = RoomChatLine(id: "own:\(UUID().uuidString)", name: author ?? "You", text: text)
            line.at = Date()
            line.mine = author == nil
            line.toEveryone = true
            line.canReply = true
            quote(reply, on: &line)
            ownLines.append(line)
        } else {
            return false
        }
        coordinator.sayToOneLink(text, answering: reply.map(guestQuote), by: author)
        return true
    }
}
