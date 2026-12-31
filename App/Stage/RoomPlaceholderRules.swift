//
//  RoomPlaceholderRules.swift
//  Greenroom Rooms
//
//  A layout chosen for the audience screen is always drawn as it is: every part keeps its place and size, and a part
//  with nothing yet shows a placeholder (plans/rooms/briefs/day-30-audience-placeholders.md). Here: which parts are
//  empty and what each says, for a layout of the room\u{2019}s own (the program) and for a ready-made set of parts (the
//  page). Words for the audience, never instructions to the host. `RoomPlaceholderArt` draws them.
//
//  Pure: Foundation only; the tests compile this file as it is.
//

import Foundation

enum RoomPlaceholder: String, CaseIterable {
    case screen, speaker, people, chat, question
    /// The logo alone: a code that would not work, a picture that is missing.
    case blank

    var words: String? {
        switch self {
        case .screen: return "The shared screen will show here"
        case .speaker: return "The speaker will show here"
        case .people: return "People will show here"
        case .chat: return "No messages yet"
        case .question: return "Questions will show here"
        case .blank: return nil
        }
    }

    init(_ role: RoomLayoutRole) {
        switch role {
        case .screen: self = .screen
        case .me, .second, .talking, .next: self = .speaker
        case .everyone, .list: self = .people
        case .chat: self = .chat
        case .question: self = .question
        case .code, .picture: self = .blank
        }
    }

    /// What a box carries in place of a room picture\u{2019}s key.
    var key: String { "hold:\(rawValue)" }
    init?(key: String) {
        guard key.hasPrefix("hold:") else { return nil }
        self.init(rawValue: String(key.dropFirst(5)))
    }

    // MARK: A layout of the room\u{2019}s own

    /// Whether this part has something to show. `placed`: who the picture put in each part. `filled`: the cards of
    /// words that have any (chat, question, a code that works, the list).
    static func has(_ part: RoomLayoutPart, placed: [String: [UInt32]], filled: Set<RoomLayoutRole>) -> Bool {
        guard let role = part.known else { return false }
        return role.isPanel ? filled.contains(role) : placed[part.id] != nil
    }

    static func nothingEmpty(_ layout: RoomOwnLayout, placed: [String: [UInt32]], filled: Set<RoomLayoutRole>) -> Bool {
        layout.parts.allSatisfy { $0.known == nil || has($0, placed: placed, filled: filled) }
    }

    // MARK: A ready-made set of parts

    /// What keeps its place on the page: the chosen parts and whatever is up. The room\u{2019}s and the recording\u{2019}s
    /// pictures follow by nature, and hold the people.
    static func kept(_ wanted: Set<RoomAudiencePart>, lit: Set<RoomAudiencePart>) -> Set<RoomAudiencePart> {
        var out = lit.union(wanted.subtracting([.room, .recording]))
        if !lit.isDisjoint(with: [.room, .recording]) { out.subtract([.people, .picture]) }
        if lit.contains(.recording) { out.remove(.sharedScreen) }
        return out
    }
}
