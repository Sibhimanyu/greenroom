//
//  RoomAudienceLayouts.swift
//  Greenroom Rooms
//
//  What the audience screen is set to, chosen like the recording (plans/rooms/briefs/day-27-audience-layouts.md):
//  the same as the room, a ready-made layout, one of the room\u{2019}s own, or what is recorded. Its tiles, what it says,
//  the layout a set of parts is when the recording follows it, and which side gives way so that the two never
//  follow each other. Pure: Foundation and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

enum RoomAudienceLayout: Hashable {
    case room, auto, recording
    case parts(Set<RoomAudiencePart>)
    case own(String)

    private static let ownWord = "own:", partsWord = "parts:"

    /// The word a change is written with.
    var word: String {
        switch self {
        case .room: return "room"
        case .auto: return "auto"
        case .recording: return "recording"
        case .own(let id): return Self.ownWord + id
        case .parts(let parts): return Self.partsWord + parts.map(\.rawValue).sorted().joined(separator: ",")
        }
    }

    init?(word: String) {
        switch word {
        case "room": self = .room
        case "auto": self = .auto
        case "recording": self = .recording
        default:
            if word.hasPrefix(Self.ownWord) { self = .own(String(word.dropFirst(Self.ownWord.count))); return }
            guard word.hasPrefix(Self.partsWord) else { return nil }
            let names = word.dropFirst(Self.partsWord.count).split(separator: ",").map(String.init)
            let parts = names.compactMap(RoomAudiencePart.init(rawValue:))
            guard parts.count == names.count else { return nil }
            self = .parts(Set(parts))
        }
    }
}

extension RoomAudienceShow {
    /// Stored beside `wanted`: Auto and an own layout have no parts of their own (`pick`).
    var layout: RoomAudienceLayout {
        get {
            if let pick, let kept = RoomAudienceLayout(word: pick) { return kept }
            if wanted == [.room] { return .room }
            if wanted == [.recording] { return .recording }
            return .parts(wanted)
        }
        set {
            switch newValue {
            case .room: wanted = [.room]; pick = nil
            case .recording: wanted = [.recording]; pick = nil
            case .parts(let parts): wanted = parts; pick = nil
            case .auto, .own: wanted = []; pick = newValue.word
            }
        }
    }
}

extension RoomAudienceShow {
    /// Chat goes beside the slides on a presenter\u{2019}s laptop that has the audience screen: with Auto, with an own
    /// layout that holds a Chat part, and with a set of parts that has Chat. `own`: the room\u{2019}s layouts.
    func laptopChat(own: [RoomOwnLayout]) -> Bool {
        switch layout {
        case .auto: return true
        case .own(let id): return own.first { $0.id == id }?.parts.contains { $0.known == .chat } == true
        default: return wanted.contains(.chat)
        }
    }
}

enum RoomAudienceLayouts {
    struct Card: Identifiable, Equatable {
        var layout: RoomAudienceLayout
        var title: String
        var tiles: [RoomRecordingViewRules.Tile]
        /// Never the title: a layout of the room\u{2019}s own may be named as a ready-made one is.
        var id: String { layout.word }
    }

    static let title = "Audience layout"
    static let sameAsRecording = "Same as recording"
    /// The recording\u{2019}s tile that follows this screen.
    static let sameAsAudience = "Same as audience screen"
    static let sameSentence = "The audience sees what you see."
    static let alsoAudience = "Use on the audience screen too"
    static let alsoRecording = "Record it too"
    static func saved(_ name: String) -> String { "Saved: \(name)" }

    /// The ready-made sets, in the order they are offered, after "Same as the room", Auto and "Same as recording".
    static let presets: [(title: String, parts: Set<RoomAudiencePart>)] = [
        ("Screen", [.sharedScreen]), ("Screen + chat", [.sharedScreen, .chat]),
        ("Screen + people", [.sharedScreen, .people]), ("People", [.people]), ("Chat", [.chat]),
        ("Questions", [.questions]), ("Picture", [.picture]), ("Picture + chat", [.picture, .chat]),
    ]

    /// What a room can never have, for the lists shown with nothing open.
    static func never(separate: Bool, questions: Bool) -> Set<RoomAudiencePart> {
        var out: Set<RoomAudiencePart> = []
        if !separate { out.insert(.recording) }
        if !questions { out.insert(.questions) }
        return out
    }

    /// The tiles: all but what the room can `never` have, in every place, open or not. `picture`: the id of the picture that is up; with nil the
    /// room has none and no set with a picture is listed. `recording`: the drawing of what is recorded now.
    static func cards(chosen: RoomAudienceLayout, own: [RoomOwnLayout],
                      never: Set<RoomAudiencePart> = [],
                      recording: [RoomRecordingViewRules.Tile]? = nil, picture: String? = nil) -> [Card] {
        func offered(_ layout: RoomAudienceLayout, _ parts: Set<RoomAudiencePart>) -> Bool {
            layout == chosen || parts.isDisjoint(with: never)
        }
        // Always first: it is what a new room has, and the way back to it.
        var out = [Card(layout: .room, title: title(.room, own: own), tiles: tiles(parts: [.room]))]
        out.append(Card(layout: .auto, title: "Auto", tiles: autoDrawing))
        if offered(.recording, [.recording]) {
            out.append(Card(layout: .recording, title: sameAsRecording, tiles: recording ?? tiles(parts: [.recording])))
        }
        for preset in presets {
            let layout = RoomAudienceLayout.parts(preset.parts)
            if preset.parts.contains(.picture) && picture == nil { continue }
            guard offered(layout, preset.parts) else { continue }
            out.append(Card(layout: layout, title: preset.title, tiles: tiles(parts: preset.parts, picture: picture)))
        }
        // A set kept from before, that is none of these: one tile of its own until another is chosen.
        if case .parts(let parts) = chosen, !presets.contains(where: { $0.parts == parts }),
           picture != nil || !parts.contains(.picture) {
            out.append(Card(layout: chosen, title: title(chosen, own: own), tiles: tiles(parts: parts, picture: picture)))
        }
        // The room\u{2019}s own after the ready-made ones, as everywhere.
        return out + own.map { Card(layout: .own($0.id), title: $0.name, tiles: RoomRecordingViewRules.card($0).tiles) }
    }

    /// The line under the picture while the chosen layout has nothing of its own to show yet. The screen keeps its
    /// places, so it waits; it does not show you. Nil: it has something, or nothing is open.
    static func waiting(_ layout: RoomAudienceLayout, facts: RoomAudienceFacts?, own: [RoomOwnLayout]) -> String? {
        guard let facts else { return nil }
        var parts: Set<RoomAudiencePart> = []
        switch layout {
        case .parts(let chosen): parts = chosen
        case .own(let id):
            if own.first(where: { $0.id == id })?.hasScreen == true { parts = [.sharedScreen] }
        case .room, .auto, .recording: return nil
        }
        if parts.contains(.sharedScreen) && !facts.sharing { return "Waits until something is shared." }
        if parts.contains(.people) && !facts.people || parts.contains(.chat) && !facts.chat {
            return "Waits until someone joins."
        }
        return nil
    }

    private static let autoDrawing = [RoomRecordingViewRules.Tile(rect: CGRect(x: 0, y: 0, width: 1, height: 1),
                                                                  tint: .honey, isAuto: true)]

    /// A set of parts, drawn where the page would put them. `picture`: the id of the one that is up.
    static func tiles(parts: Set<RoomAudiencePart>, picture: String? = nil) -> [RoomRecordingViewRules.Tile] {
        typealias Tile = RoomRecordingViewRules.Tile
        let page = CGSize(width: 1920, height: 1080)
        func share(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX / page.width, y: r.minY / page.height, width: r.width / page.width, height: r.height / page.height)
        }
        let made = AudienceScreenLayout.arrange(page: page, parts: parts, people: parts == [.people] ? 9 : 3,
                                                aspect: page.width / page.height)
        var out: [Tile] = []
        if let rect = made.screen {
            let screen = parts.contains(.sharedScreen)
            var tile = Tile(rect: share(rect), tint: screen ? .wheat : .sage, isScreen: screen)
            // A share takes the picture\u{2019}s place, as on the page.
            if !screen && parts.contains(.picture) {
                (tile.picture, tile.whole) = (picture.map(RoomPictureRules.key) ?? "", true)
            }
            out.append(tile)
        }
        let tints = RoomTint.allCases
        out += made.people.enumerated().map { Tile(rect: share($0.element), tint: tints[$0.offset % tints.count]) }
        if let rect = made.questions { out.append(Tile(rect: share(rect), tint: .honey)) }
        if let rect = made.chat { out.append(Tile(rect: share(rect), tint: .oat)) }
        if let rect = made.code { out.append(Tile(rect: share(rect), tint: .oat)) }
        // Alone, with a page of its own.
        if made.page != nil {
            out.append(Tile(rect: CGRect(x: 0.04, y: 0.06, width: 0.92, height: 0.88),
                            tint: made.page == .questions ? .honey : .oat))
        }
        return out
    }

    /// The drawing of what is chosen, for the recording\u{2019}s "Same as audience screen" tile.
    static func tiles(for layout: RoomAudienceLayout, own: [RoomOwnLayout],
                      picture: String? = nil) -> [RoomRecordingViewRules.Tile] {
        switch layout {
        case .auto: return autoDrawing
        case .room: return tiles(parts: [.room])
        case .recording: return tiles(parts: [.recording])
        case .parts(let parts): return tiles(parts: parts, picture: picture)
        case .own(let id): return own.first { $0.id == id }.map { RoomRecordingViewRules.card($0).tiles } ?? []
        }
    }

    static func title(_ layout: RoomAudienceLayout, own: [RoomOwnLayout]) -> String {
        switch layout {
        case .room: return RoomAudiencePart.room.title
        case .auto: return "Auto"
        case .recording: return sameAsRecording
        case .own(let id): return own.first { $0.id == id }?.name ?? RoomOwnRules.newName
        case .parts(let parts):
            if let preset = presets.first(where: { $0.parts == parts }) { return preset.title }
            let words = RoomAudiencePart.allCases.filter(parts.contains).map(\.title)
            guard let first = words.first else { return "Your room\u{2019}s name" }
            return ([first] + words.dropFirst().map { $0.lowercased() }).joined(separator: " + ")
        }
    }

    /// The name before the sentence. An own layout\u{2019}s sentence names it, and "Same as the room" is said by the
    /// sentence alone.
    static func titled(_ layout: RoomAudienceLayout, own: [RoomOwnLayout]) -> String {
        switch layout {
        case .room, .own: return ""
        default: return title(layout, own: own)
        }
    }

    /// Under the picture where nothing is showing to speak of: Room settings, and the screen\u{2019}s card in Displays. A
    /// set of parts and Auto are said by their name alone.
    static func kept(_ layout: RoomAudienceLayout, own: [RoomOwnLayout], separate: Bool)
        -> (title: String, sentence: String) {
        switch layout {
        case .auto, .parts: return (titled(layout, own: own), "")
        case .room, .recording, .own:
            return (titled(layout, own: own), sentence(layout, lit: [], own: own, separate: separate))
        }
    }

    /// What is on the screen now and why, in the recording sentence\u{2019}s words. `lit`: the parts up; `talker`: who
    /// Auto has beside the screen.
    static func sentence(_ layout: RoomAudienceLayout, lit: Set<RoomAudiencePart>, own: [RoomOwnLayout],
                         separate: Bool = false, talker: String? = nil) -> String {
        switch layout {
        case .room: return sameSentence
        case .recording: return separate ? "The audience sees what is recorded." : sameSentence
        case .own(let id):
            guard let found = own.first(where: { $0.id == id }) else {
                return "That layout was deleted. \(sameSentence)"
            }
            return "Your layout \u{201C}\(found.name)\u{201D}"
        case .auto:
            var words: String
            if lit.contains(.sharedScreen) {
                words = lit.contains(.people) ? (talker.map { "The screen, and \($0) who is talking" } ?? "The screen, and whoever is talking") : "Only the screen"
            } else if lit.contains(.people) {
                words = "Only the participants"
            } else {
                words = "The room, as you see it"
            }
            return lit.contains(.questions) ? words + ", with the question" : words
        case .parts:
            let words = RoomAudiencePart.allCases.filter(lit.contains).map(\.title)
            guard !words.isEmpty else { return "Nothing chosen is here now" }
            return RoomSetupRules.sentence(words)
        }
    }
}

// MARK: Auto

/// The audience\u{2019}s Auto. The hall sees the presenter already, so it never puts you beside your own slides: a shared
/// screen alone, with whoever is talking from elsewhere beside it; with nothing shared, the people from elsewhere;
/// else the room. A question put up is beside whatever is there. Held, so nothing flickers.
struct RoomAudienceAuto: Equatable {
    static let talkFor: TimeInterval = 1
    static let stays: TimeInterval = 6
    /// A breath inside a sentence does not start the second over.
    static let pause: TimeInterval = 0.5

    /// Who is beside the screen.
    private(set) var person: String?
    private var began: [String: TimeInterval] = [:]
    private var heard: [String: TimeInterval] = [:]
    /// The last moment `person` was talking.
    private var talked: TimeInterval = 0

    /// `talking`: who from elsewhere has their sound on. `present`: those from elsewhere who are here.
    mutating func parts(_ facts: RoomAudienceFacts, talking: Set<String>, question: Bool, now: TimeInterval,
                        present: Set<String>? = nil) -> Set<RoomAudiencePart> {
        for (id, at) in heard where now - at > Self.pause && !talking.contains(id) { heard[id] = nil; began[id] = nil }
        for id in talking {
            if began[id] == nil { began[id] = now }
            heard[id] = now
        }
        if let person, present?.contains(person) == false { self.person = nil }
        if let person, talking.contains(person) { talked = now }
        if person == nil || now - talked >= Self.stays {
            let due = talking.filter { now - (began[$0] ?? now) >= Self.talkFor && present?.contains($0) != false }
            let next = due.min { (began[$0] ?? now, $0) < (began[$1] ?? now, $1) }
            if let next { person = next; talked = now }
            else if now - talked >= Self.stays { person = nil }
        }
        var out: Set<RoomAudiencePart>
        if facts.sharing {
            out = person == nil ? [.sharedScreen] : [.sharedScreen, .people]
        } else {
            out = facts.remote ? [.people] : [.room]
        }
        if question, facts.questionsOn, facts.questionsReason == nil { out.insert(.questions) }
        return out
    }

    /// When it is to be looked at again though nothing changes. Nil: not until something does.
    func wakes(after now: TimeInterval) -> TimeInterval? {
        var at = began.values.map { $0 + Self.talkFor }
        if person != nil { at.append(talked + Self.stays) }
        return at.filter { $0 > now }.min()
    }
}
