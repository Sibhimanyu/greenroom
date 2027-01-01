//
//  RoomPeopleScreenRules.swift
//  Greenroom Rooms
//
//  The people screen as plain decisions: who is on it, how they are laid out, what it says when nobody is there,
//  and what it asks of the video feed.
//

import Foundation

struct RoomPeopleScreenPerson: Identifiable, Equatable {
    var id: String
    var name: String
    var hasCamera: Bool
    var isTalking = false
    var tint: RoomTint = .wheat
    var isMuted = false
    var isYou = false
    /// Never set by `from`: the audience screen is made of those.
    var reaction: String? = nil
    var handUp = false
    /// "Ravi, no camera".
    var label: String { hasCamera ? name : "\(name), no camera" }
    /// As the stage picture and the people list have them.
    var initials: String { FaceTile.initials(name) }
}

struct RoomPeopleScreenContent: Equatable {
    var people: [RoomPeopleScreenPerson] = []
    var chat: [RoomChatLine] = []
    /// The first at the door.
    var door: RoomKnock?
    /// Turned away already: still here to be let in, and there is no "Not now" left to press.
    var doorWaits = false
    /// Several guests at once.
    var doors: [RoomKnock]? = nil
    /// The room lets people in by itself already.
    var comesStraightIn = false

    static let empty = "Nobody has joined yet."
    static let chatLines = 12

    /// The program's number for a person on the list: a call guest's own, or the one the one link gave a direct
    /// guest. Nil for anyone whose picture is not in the people feed.
    static func pictureID(_ person: String, direct: (String) -> UInt32?) -> UInt32? {
        if person.hasPrefix("zoom:") { return UInt32(person.dropFirst("zoom:".count)) }
        if person.hasPrefix("direct:") { return direct(String(person.dropFirst("direct:".count))) }
        return nil
    }

    /// From what the room already shows. You are never on it.
    static func from(_ m: RoomModel, talking: Set<String>) -> RoomPeopleScreenContent {
        RoomPeopleScreenContent(
            people: m.participants.filter { $0.isRemote && !$0.isYou }.map {
                RoomPeopleScreenPerson(id: $0.id, name: $0.name, hasCamera: $0.cameraOn, isTalking: talking.contains($0.id),
                                     tint: $0.tint, isMuted: !$0.micOn)
            },
            // Others may see this list: only what went to everyone (`RoomOpenChat`).
            chat: RoomOpenChat.lines(m.chat).suffix(chatLines).map { line in
                var line = line
                line.canAsk = false
                return line
            },
            door: m.knocks.first { !$0.lettingIn } ?? m.knocks.first ?? m.waiting.first, doorWaits: m.knocks.isEmpty, doors: RoomLetAll.list(m.knocks),
            comesStraightIn: m.room.autoAdmit == true)
    }

    /// Where this many faces go in `size`: every tile 16 by 9, as large as they can all be, the rows in the
    /// middle. A short last row keeps the others' tile size.
    static func places(_ count: Int, in size: CGSize, gap: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        func width(_ columns: Int) -> CGFloat {
            let rows = CGFloat((count + columns - 1) / columns)
            return min((size.width - gap * CGFloat(columns - 1)) / CGFloat(columns),
                       (size.height - gap * (rows - 1)) / rows * 16 / 9)
        }
        var columns = 1
        for more in 1...count where width(more) > width(columns) + 0.5 { columns = more }
        let tile = CGSize(width: max(width(columns), 0), height: max(width(columns), 0) * 9 / 16)
        let rows = (count + columns - 1) / columns
        let top = (size.height - tile.height * CGFloat(rows) - gap * CGFloat(rows - 1)) / 2
        return (0..<count).map { index in
            let row = index / columns, inRow = min(columns, count - index / columns * columns)
            let left = (size.width - tile.width * CGFloat(inRow) - gap * CGFloat(inRow - 1)) / 2
            return CGRect(x: left + CGFloat(index % columns) * (tile.width + gap),
                          y: top + CGFloat(row) * (tile.height + gap), width: tile.width, height: tile.height)
        }
    }


}

/// The people's tiles on your second display.
enum RoomPeopleWindowRules {
    static let gap: CGFloat = 10
    /// Narrower than this a face and a name are no longer read.
    static let readable: CGFloat = 150

    /// Guests first, you last: participants only, so not your second camera.
    static func people(_ m: RoomModel, talking: Set<String>) -> [RoomPeopleScreenPerson] {
        let guests = RoomPeopleScreenContent.from(m, talking: talking).people.map { marked($0, m) }
        guard let you = m.onStage.first(where: \.isYou) else { return guests }
        return guests + [marked(RoomPeopleScreenPerson(id: you.id, name: "You", hasCamera: you.cameraOn,
                                                       isTalking: talking.contains(you.id), tint: you.tint,
                                                       isMuted: !m.micOn, isYou: true), m)]
    }

    /// Their emoji and hand, for this Mac\u{2019}s own tiles; never for the audience screen.
    static func marked(_ tile: RoomPeopleScreenPerson, _ m: RoomModel) -> RoomPeopleScreenPerson {
        guard let person = m.people.first(where: { $0.id == tile.id }) else { return tile }
        var tile = tile
        tile.reaction = person.reaction
        tile.handUp = person.hand != nil
        return tile
    }

    /// Everyone fitted in `size` while they stay readable; else as many readable columns as there is room for,
    /// and the rest is scrolled to.
    static func grid(_ count: Int, in size: CGSize) -> (columns: Int, width: CGFloat, scrolls: Bool) {
        let fitted = RoomPeopleScreenContent.places(count, in: size, gap: gap)
        if let width = fitted.first?.width, width >= min(readable, size.width) - 0.5 {
            let top = fitted[0].minY
            return (fitted.filter { abs($0.minY - top) < 0.5 }.count, width, false)
        }
        let columns = max(1, Int((size.width + gap) / (readable + gap)))
        return (columns, max((size.width - gap * CGFloat(columns - 1)) / CGFloat(columns), 0), true)
    }
}

/// My second display (day 6): which pieces are on it. Where they go is `SecondDisplayLayout`. Nobody arranges them.
enum SecondDisplayRules {
    /// What was chosen for it, and nothing takes a piece away: one that also has a window of its own is in both
    /// (day 31: popped out on the main screen, the Recording panel went from here).
    static func shown(_ ticked: [SecondPiece]) -> [SecondPiece] {
        SecondPiece.allCases.filter(ticked.contains)
    }

    static func title(_ piece: SecondPiece) -> String {
        switch piece {
        case .everyone: return "Gallery"
        case .list: return "Participants"
        case .speaker: return "Speaker"
        case .recording: return "Recording"
        case .questions: return "Questions"
        case .chat: return "Chat"
        }
    }

    static func line(_ piece: SecondPiece) -> String {
        switch piece {
        case .everyone: return "Everybody\u{2019}s picture"
        case .list: return "Names, and who is muted"
        case .speaker: return "Whoever is talking"
        case .recording: return "What is recorded, and its layouts"
        case .questions: return "What people ask"
        case .chat: return "Read and write"
        }
    }

    static let questionsOff = "Turn on Questions first."
    /// The step's rows, as they are listed.
    static let listed: [SecondPiece] = [.everyone, .speaker, .list, .recording, .chat, .questions]
}
