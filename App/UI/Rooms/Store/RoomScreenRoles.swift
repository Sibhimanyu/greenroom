//
//  RoomScreenRoles.swift
//  Greenroom Rooms
//
//  The room's screens (day 28): the Audience screen, My screen, My second screen. A screen is a role with its own
//  layout; a display is a device that is given one, so the layout never belongs to the device. This is the one place
//  that knows what the screens are, what they are called and how an older room's displays become them. Pure.
//

import Foundation

/// One of your own screens. The Audience screen is not one of these: its layout is `RoomSetup.audience`.
struct RoomMyScreen: Codable, Equatable, Identifiable {
    /// "mine", "mine2", "mine3", "mine4".
    var id: String
    /// What you call it. Nil: "My screen", "My second screen".
    var name: String? = nil
    var pieces: [SecondPiece] = SecondPiece.first
    /// The room's own layout it has, instead of a ready-made set of pieces.
    var own: String? = nil

    var show: DisplayShow { .mine(pieces, own: own) }

    init(id: String, name: String? = nil, pieces: [SecondPiece] = SecondPiece.first, own: String? = nil) {
        (self.id, self.name, self.pieces, self.own) = (id, name, pieces, own)
    }

    private enum Key: String, CodingKey { case id, name, pieces, own }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.kept(.name)
        pieces = c.contains(.pieces) ? c.list(.pieces) : SecondPiece.first
        own = c.kept(.own)
    }
}

/// What a display is given.
enum RoomScreenRole: Hashable {
    case audience, nothing
    /// One of yours, by `RoomMyScreen.id`. An id no screen has yet, among the four, makes that screen.
    case mine(String)

    /// "audience", "nothing", or the screen's id.
    var word: String {
        switch self {
        case .audience: return "audience"
        case .nothing: return "nothing"
        case .mine(let id): return id
        }
    }

    init(word: String) {
        switch word {
        case "audience": self = .audience
        case "nothing": self = .nothing
        default: self = .mine(word)
        }
    }
}

/// One change to the room's screens themselves, with no display needed.
enum RoomScreenEdit: Equatable {
    case add
    /// "" takes the name off.
    case rename(String, String)
    case layout(String, [SecondPiece], own: String?)
    case remove(String)
    /// Two of yours change layouts.
    case swap(String, String)
}

enum RoomScreenRoles {
    static let most = 4
    static let ids = ["mine", "mine2", "mine3", "mine4"]
    static let audienceTitle = "Audience screen"
    static let titles = ["My screen", "My second screen", "My third screen", "My fourth screen"]
    static let newTitle = "New screen for me"
    static let maxName = 24

    /// Its name, or what its place among yours is called.
    static func title(_ id: String, in screens: [RoomMyScreen]) -> String {
        guard let at = screens.firstIndex(where: { $0.id == id }) else { return titles[0] }
        return screens[at].name ?? titles[min(at, titles.count - 1)]
    }

    static func title(_ role: RoomScreenRole, in screens: [RoomMyScreen]) -> String {
        switch role {
        case .audience: return audienceTitle
        case .nothing: return "Nothing"
        case .mine(let id): return title(id, in: screens)
        }
    }

    /// The next one of yours; nil when there are four.
    static func nextID(_ screens: [RoomMyScreen]) -> String? {
        screens.count >= most ? nil : ids.first { id in !screens.contains { $0.id == id } }
    }

    static func same(_ screen: RoomMyScreen, _ pieces: [SecondPiece], _ own: String?) -> Bool {
        Set(screen.pieces) == Set(pieces) && screen.own == own
    }

    static func name(_ raw: String) -> String? {
        let cut = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxName))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cut.isEmpty ? nil : cut
    }

    /// The edit made to the list. The first one is always there.
    static func apply(_ edit: RoomScreenEdit, to screens: inout [RoomMyScreen]) {
        func at(_ id: String) -> Int? { screens.firstIndex { $0.id == id } }
        switch edit {
        case .add:
            guard let id = nextID(screens) else { return }
            var made = RoomMyScreen(id: id)
            screens.append(made)
            // Somebody may have called one of theirs what this place is called: the next free title instead.
            let taken = Set(screens.dropLast().indices.map { title(screens[$0].id, in: screens) })
            if taken.contains(title(id, in: screens)) {
                made.name = titles.first { !taken.contains($0) }
                screens[screens.count - 1] = made
            }
        case .rename(let id, let raw):
            if let i = at(id) { screens[i].name = name(raw) }
        case .layout(let id, let pieces, let own):
            if let i = at(id) { (screens[i].pieces, screens[i].own) = (pieces, own) }
        case .remove(let id):
            if screens.count > 1, let i = at(id) { screens.remove(at: i) }
        case .swap(let a, let b):
            guard let i = at(a), let j = at(b) else { return }
            let (first, second) = (screens[i], screens[j])
            (screens[i].pieces, screens[i].own) = (second.pieces, second.own)
            (screens[j].pieces, screens[j].own) = (first.pieces, first.own)
        }
    }

    /// An older room's private displays become screens of yours, in the order kept: equal layouts are one screen. A
    /// display that already has a screen is left as it is. A room with none yet takes its first from the first of
    /// these, so nothing on a display changes. Past four different layouts a display has none, and is asked.
    static func read(_ answers: inout [ScreenAnswer], into screens: inout [RoomMyScreen]) {
        var taken = Set(answers.compactMap(\.role))
        for i in answers.indices where answers[i].role == nil {
            guard case .mine(let pieces, let own) = answers[i].show else { continue }
            if let found = screens.first(where: { same($0, pieces, own) }) {
                answers[i].role = found.id
            } else if taken.isEmpty, !screens.isEmpty {
                (screens[0].pieces, screens[0].own) = (pieces, own)
                answers[i].role = screens[0].id
            } else if let id = nextID(screens) {
                screens.append(RoomMyScreen(id: id, pieces: pieces, own: own))
                answers[i].role = id
            }
            if let role = answers[i].role { taken.insert(role) }
        }
    }

    /// Every display shows its screen's layout as it is now; one whose screen is gone is no longer remembered.
    static func settle(_ answers: inout [ScreenAnswer], with screens: [RoomMyScreen]) {
        answers = answers.compactMap { answer in
            guard let role = answer.role, answer.use == .people else { return answer }
            guard let screen = screens.first(where: { $0.id == role }) else { return nil }
            var out = answer
            out.show = screen.show
            return out
        }
    }
}

extension RoomSetup {
    /// Your screens, the first one first. There is always one. Setting them moves every display to its screen's
    /// layout, and forgets the answer of a display whose screen is gone.
    var myScreens: [RoomMyScreen] {
        get {
            [RoomMyScreen(id: mineID ?? RoomScreenRoles.ids[0], name: mineName,
                          pieces: uses?.pieces ?? SecondPiece.first, own: mineLayout)] + moreScreens
        }
        set {
            guard let first = newValue.first else { return }
            mineID = first.id == RoomScreenRoles.ids[0] ? nil : first.id
            mineName = first.name
            mineLayout = first.own
            if first.pieces != (uses?.pieces ?? SecondPiece.first) {
                var next = uses ?? RoomScreenUses()
                next.pieces = first.pieces
                uses = next
            }
            moreScreens = Array(newValue.dropFirst())
            RoomScreenRoles.settle(&screens, with: newValue)
        }
    }

    mutating func edit(_ edit: RoomScreenEdit) {
        var list = myScreens
        RoomScreenRoles.apply(edit, to: &list)
        myScreens = list
    }

    /// After the first screen\u{2019}s pieces or layout were set by themselves: its displays follow.
    mutating func settleScreens() {
        RoomScreenRoles.settle(&screens, with: myScreens)
    }

    /// An older room's private displays become screens of yours. Reading twice changes nothing.
    mutating func readScreens() {
        var list = myScreens
        RoomScreenRoles.read(&screens, into: &list)
        myScreens = list
    }
}

extension ScreenAnswer {
    /// What this display was given.
    var given: RoomScreenRole {
        switch use {
        case .audience: return .audience
        case .nothing: return .nothing
        case .people: return .mine(role ?? "")
        }
    }
}
