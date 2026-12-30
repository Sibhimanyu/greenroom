//
//  RoomFaceRules.swift
//  Greenroom Rooms
//
//  Which picture stands for a person (day 30). A `RoomFace` says whose: the call picture by user id, else the
//  account photo by email. None: their initials on their colour. Never by name: two people can share one.
//  Pure; the pictures themselves are held in memory by `RoomFaceShelf`, loaded by `Live/RoomFaceLoader`.
//

import Foundation

/// A call picture. User ids are not stable across calls, so the call it was in is part of it.
struct RoomCallFace: Hashable {
    var visit: Int
    var id: UInt32
}

struct RoomFace: Hashable {
    var call: RoomCallFace? = nil
    var email: String? = nil

    /// Nil when there is neither: the initials stand.
    init?(call: RoomCallFace? = nil, email: String? = nil) {
        let email = email.flatMap { $0.contains("@") ? $0 : nil }
        guard call != nil || email != nil else { return nil }
        self.call = call
        self.email = email
    }
}

/// What the pictures remember of the open room; nothing of it reaches the next.
struct RoomFaceHeld {
    var roomID: UUID?
    /// Each chat line\u{2019}s picture, kept through a new call and a leaving.
    var book: [String: RoomFace] = [:]
    var wanted: Set<RoomFace> = []
    /// Set by the store from the helper code: who asked, is joining or is away, and signed in.
    var emails: [String: String] = [:]

    /// Another room than the one held: all of it goes, but the addresses just given for this one. True then.
    mutating func enter(_ id: UUID) -> Bool {
        guard roomID != id else { return false }
        self = RoomFaceHeld(roomID: id, emails: emails)
        return true
    }
}

enum RoomFaceRules {
    struct Known: Equatable {
        /// Which call this is.
        var visit = 0
        /// Your user id in it; 0 with none.
        var myCallID: UInt32 = 0
        var myEmail: String? = nil
        /// Person or knock id to the address they signed in with, or were invited by.
        var emails: [String: String] = [:]
    }

    /// "you", "zoom:12", "crew:abc"\u{2026}
    static func face(of id: String, _ known: Known) -> RoomFace? {
        func call(_ user: UInt32) -> RoomCallFace? { user == 0 ? nil : RoomCallFace(visit: known.visit, id: user) }
        if id == "you" { return RoomFace(call: call(known.myCallID), email: known.myEmail) }
        if id.hasPrefix("zoom:") { return RoomFace(call: UInt32(id.dropFirst("zoom:".count)).flatMap(call)) }
        return RoomFace(email: known.emails[id])
    }

    /// `book`: the picture each chat line had when it came, which it keeps whatever happens to the call.
    static func apply(_ model: inout RoomModel, _ known: Known, book: inout [String: RoomFace]) {
        for i in model.people.indices { model.people[i].face = face(of: model.people[i].id, known) }
        for i in model.knocks.indices { model.knocks[i].face = face(of: model.knocks[i].id, known) }
        for i in model.feedback.indices { model.feedback[i].face = model.feedback[i].authorID.flatMap { face(of: $0, known) } }
        for i in model.chat.indices {
            let line = model.chat[i]
            // Your own draw none in the app; the audience screen\u{2019}s card names you, so they carry yours.
            if line.mine {
                if line.name == "You" { model.chat[i].face = face(of: "you", known) }
                continue
            }
            if let had = book[line.id] { model.chat[i].face = had; continue }
            // A team line in a presenter's conversation is another writer than the one it is with.
            let writer = line.senderID ?? (line.partner?.hasPrefix("crew:") == true && !line.team ? line.partner : nil)
            guard let face = writer.flatMap({ face(of: $0, known) }) else { continue }
            model.chat[i].face = face
            book[line.id] = face
        }
        let person = { (p: inout RoomChatPerson) in p.face = face(of: p.id, known) }
        for i in model.chatPanel.people.indices { person(&model.chatPanel.people[i]) }
        for i in model.chatPanel.conversations.indices { person(&model.chatPanel.conversations[i].person) }
        if model.chatPanel.to != nil { person(&model.chatPanel.to!) }
    }

    /// The audience screen is read by the room: your lines, and quotes of them, carry your name there, never
    /// "You". "Host" only when no name is known.
    static func named(_ lines: [RoomChatLine], host: String) -> [RoomChatLine] {
        let own = host.isEmpty || host == "You" ? "Host" : host
        return lines.map { line in
            var line = line
            if line.mine && line.name == "You" { line.name = own }
            if let quote = line.quote, quote.hasPrefix("You: ") { line.quote = own + quote.dropFirst("You".count) }
            return line
        }
    }

    /// A window others see on your share carries no picture: initials only.
    static func none(_ model: inout RoomModel) {
        for i in model.people.indices { model.people[i].face = nil }
        for i in model.chat.indices { model.chat[i].face = nil }
    }
}
