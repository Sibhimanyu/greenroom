//
//  RoomOwnLayout.swift
//  Greenroom Rooms
//
//  A recording layout of the host\u{2019}s own (plans/rooms/briefs/day-26-own-layouts.md): parts on the 16:9 picture, each a
//  role ("me", "whoever is talking"), never a named person, so it works in any session. Kept in `RoomSetup`; a role,
//  shape or field this build does not know is kept as it came. The list's presses (save, rename, duplicate, delete)
//  and the editor's small changes are here; moving and sizing with guides are `ShotEditorRules` on the parts' rects.
//
//  Pure: Foundation and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

enum RoomLayoutRole: String, CaseIterable {
    case screen, me, second, talking, next, everyone, list, chat, question, code, picture

    var title: String {
        switch self {
        case .screen: return "Screen"
        case .me: return "Me"
        case .second: return "Second camera"
        case .talking: return "Active speaker"
        case .next: return "Second speaker"
        case .everyone: return "Gallery"
        case .list: return "Participants"
        case .chat: return "Chat"
        case .question: return "Question"
        case .code: return "Code to ask"
        case .picture: return "Picture"
        }
    }

    /// Only your own cameras have a person mask, so only they can be cut out.
    var isOwnCamera: Bool { self == .me || self == .second }

    /// A card of words (who is here, the chat, the question put up, the code to ask), drawn by `RoomPanelArt`: square or rounded,
    /// no Fill or Whole.
    var isPanel: Bool { self == .list || self == .chat || self == .question || self == .code }

    /// The shapes the part\u{2019}s bar offers: Cutout for your own cameras, and nowhere else (not shown as off).
    var shapes: [LayerShape] {
        if isPanel { return [.rectangle, .rounded] }
        return isOwnCamera ? [.rectangle, .rounded, .circle, .cutout] : [.rectangle, .rounded, .circle]
    }

    static func title(of shape: LayerShape) -> String { shape == .rectangle ? "Square" : shape.title }
}

/// The colours offered behind a layout\u{2019}s parts. A layout keeps the word; sand, the room\u{2019}s own, is kept as none.
enum RoomGround: String, CaseIterable {
    case sand, white, grey, green, black

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// What a layout keeps: no word for sand.
    var word: String? { self == .sand ? nil : rawValue }

    /// The colour of a layout\u{2019}s word. Sand for none, and for one this build does not know.
    init(word: String?) { self = word.flatMap(RoomGround.init(rawValue:)) ?? .sand }

    /// As DESIGN.md has them: the card, `--faint`, `--brand-deep` and the dark page. Nil: the room\u{2019}s sand.
    var hex: Int? {
        switch self {
        case .sand: return nil
        case .white: return 0xFFFFFF
        case .grey: return 0x98A2B3
        case .green: return 0x00401C
        case .black: return 0x0F1115
        }
    }

    /// What is drawn straight on it needs a light edge.
    var isDark: Bool { self == .green || self == .black }
}

/// A part drawn from words (`RoomPanelFeed` makes its card).
enum RoomPanelKind: String {
    case list, chat, question, code

    /// What a part's box carries in place of a room picture's key.
    var key: String { "panel:\(rawValue)" }
    init?(key: String) {
        guard key.hasPrefix("panel:") else { return nil }
        self.init(rawValue: String(key.dropFirst("panel:".count)))
    }
    init?(role: RoomLayoutRole) { self.init(rawValue: role.rawValue) }
}

struct RoomLayoutPart: Codable, Equatable, Identifiable {
    var id: String
    /// A `RoomLayoutRole` word; one from a newer build is kept and not drawn.
    var role: String
    /// Shares of the picture, from the top left.
    var rect: UnitRect
    /// A `LayerShape` word.
    var shape: String
    /// The whole picture shows inside the box; off: it fills the box, cropped.
    var whole: Bool
    /// A room picture\u{2019}s key (`RoomPictureRules.key`), for the picture part.
    var picture: String?
    /// How many people it holds, in a copy of a ready-made layout (`RoomReadyLayouts`). Nil: as its role does.
    var most: Int?

    init(id: String = UUID().uuidString, role: RoomLayoutRole, rect: UnitRect, shape: LayerShape = .rounded,
         whole: Bool? = nil, picture: String? = nil) {
        self.id = id
        self.role = role.rawValue
        self.rect = rect
        self.shape = shape.rawValue
        self.whole = whole ?? (role == .screen)
        self.picture = picture
    }

    var known: RoomLayoutRole? { RoomLayoutRole(rawValue: role) }

    /// The shape as drawn: rounded for one this build does not know, and for a cutout of anything but your cameras.
    var drawnShape: LayerShape {
        let made = LayerShape(rawValue: shape) ?? .rounded
        if known?.isPanel == true { return made == .rectangle ? .rectangle : .rounded }
        return made == .cutout && known?.isOwnCamera != true ? .rounded : made
    }

    private enum Key: String, CodingKey { case id, role, rect, shape, whole, picture, most }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        role = try c.decode(String.self, forKey: .role)
        rect = try c.decode(UnitRect.self, forKey: .rect)
        shape = (try? c.decode(String.self, forKey: .shape)) ?? LayerShape.rounded.rawValue
        whole = (try? c.decode(Bool.self, forKey: .whole)) ?? false
        picture = try? c.decode(String.self, forKey: .picture)
        most = (try? c.decode(Int.self, forKey: .most)).flatMap { $0 > 0 ? $0 : nil }
    }
}

/// Which of your cameras a drawn layout cuts out: only then is the camera asked to find the person.
struct RoomCutouts: Equatable {
    var me = false
    var second = false
    func or(_ other: RoomCutouts) -> RoomCutouts { .init(me: me || other.me, second: second || other.second) }
}

struct RoomOwnLayout: Codable, Equatable, Identifiable {
    /// Short enough and plain enough for the web to name it (`own:<id>`).
    var id: String
    var name: String
    /// Back to front.
    var parts: [RoomLayoutPart]
    /// Set only on the editor\u{2019}s draft of an audience layout: the shape of the page it is drawn on (width over
    /// height). Nil, as on every layout that is kept: the program\u{2019}s own picture.
    var canvasShape: Double?
    /// Made for One picture (`RoomPictureLayout`): listed there. Nil on every other.
    var forPicture: Bool?
    /// The colour behind everything, a `RoomGround` word; one from a newer build is kept and drawn as none.
    var ground: String?

    init(id: String = UUID().uuidString, name: String, parts: [RoomLayoutPart] = []) {
        self.id = id
        self.name = name
        self.parts = parts
    }

    private enum Key: String, CodingKey { case id, name, parts, forPicture, ground }
    private struct Readable: Decodable {
        let part: RoomLayoutPart?
        init(from decoder: Decoder) throws { part = try? RoomLayoutPart(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? RoomOwnRules.newName
        parts = ((try? c.decode([Readable].self, forKey: .parts)) ?? []).compactMap(\.part)
        forPicture = try? c.decodeIfPresent(Bool.self, forKey: .forPicture)
        ground = try? c.decodeIfPresent(String.self, forKey: .ground)
    }

    var mode: RoomRecordingMode { .own(id) }
    /// It holds the code to ask: listed for the audience screen alone.
    var audienceOnly: Bool { parts.contains { $0.known == .code } }
    var hasScreen: Bool { parts.contains { $0.known == .screen } }
    var canSave: Bool { parts.contains { $0.known != nil } && !name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The parts drawn as cutouts, of those in `placed` (nil: all of them).
    func cutouts(placed: [String: [UInt32]]? = nil) -> RoomCutouts {
        let cut = parts.filter { $0.drawnShape == .cutout && (placed == nil || placed?[$0.id] != nil) }
        return RoomCutouts(me: cut.contains { $0.known == .me }, second: cut.contains { $0.known == .second })
    }

    // MARK: The editor\u{2019}s changes

    func part(_ id: String) -> RoomLayoutPart? { parts.first { $0.id == id } }

    mutating func change(_ id: String, _ change: (inout RoomLayoutPart) -> Void) {
        if let at = parts.firstIndex(where: { $0.id == id }) { change(&parts[at]) }
    }

    /// The other parts\u{2019} places, for the guides (`ShotEditorRules.snapMove` and `snapResize`).
    func neighbours(of id: String) -> [UnitRect] { parts.filter { $0.id != id }.map(\.rect) }

    /// What "Add" offers: a part used once is not offered twice, and the second camera only if there is one.
    /// The code to ask is offered to the audience screen's editor alone (`audience`).
    func addable(secondCamera: Bool, audience: Bool = false) -> [RoomLayoutRole] {
        RoomLayoutRole.allCases.filter { role in
            (role != .second || secondCamera) && (role != .code || audience) && !parts.contains { $0.known == role }
        }
    }

    /// A new part on top, at the scene editor\u{2019}s own first sizes. The new part\u{2019}s id, or nil if it is there already.
    @discardableResult
    mutating func add(_ role: RoomLayoutRole, picture: String? = nil) -> String? {
        guard !parts.contains(where: { $0.known == role }) else { return nil }
        let like: ShotRole
        switch role {
        case .screen: like = .share
        case .me, .second, .talking, .next: like = .mainCamera
        case .everyone: like = .everyoneGrid
        case .chat, .list: like = .chat
        case .question, .code, .picture: like = .sharer
        }
        let part = RoomLayoutPart(role: role, rect: ShotEditorRules.defaultRect(for: like, existing: parts.count), picture: picture)
        parts.append(part)
        return part.id
    }

    /// The part to choose after it: the one below it, else the one above.
    @discardableResult
    mutating func remove(_ id: String) -> String? {
        guard let at = parts.firstIndex(where: { $0.id == id }) else { return nil }
        parts.remove(at: at)
        return parts.isEmpty ? nil : parts[max(0, min(at - 1, parts.count - 1))].id
    }

    /// Forward (1) or Back (-1), one place.
    mutating func move(_ id: String, by step: Int) {
        guard let at = parts.firstIndex(where: { $0.id == id }), parts.indices.contains(at + step) else { return }
        parts.swapAt(at, at + step)
    }
}

/// The room\u{2019}s list of them.
enum RoomOwnRules {
    static let newName = "My layout"
    static let make = "Make your own"

    /// A short name from what is in it, the largest part first: "Screen + chat". Nil with nothing in it.
    /// `mine`: for My display, where the screen\u{2019}s place is the recording\u{2019}s panel.
    static func suggested(_ layout: RoomOwnLayout, mine: Bool = false) -> String? {
        var roles: [RoomLayoutRole] = []
        let bySize = layout.parts.enumerated().sorted {
            let (a, b) = ($0.element.rect.w * $0.element.rect.h, $1.element.rect.w * $1.element.rect.h)
            return a == b ? $0.offset < $1.offset : a > b
        }
        for (_, part) in bySize { if let role = part.known, !roles.contains(role) { roles.append(role) } }
        func word(_ role: RoomLayoutRole) -> String {
            switch role {
            case .talking: return "Speaker"
            // Beside the speaker it is the second one.
            case .next: return "Second speaker"
            case .everyone: return "Gallery"
            default: return mine && role == .screen ? "Recording" : role.title
            }
        }
        guard let first = roles.first.map(word) else { return nil }
        let rest = roles.dropFirst().map { word($0).lowercased() }
        switch rest.count {
        case 0: return "\(first) only"
        case 1, 2: return ([first] + rest).joined(separator: " + ")
        default: return "\(first) + \(rest.count) more"
        }
    }

    /// Nobody typed this name: it is the suggested one or the plain "My layout", numbered or not.
    static func isOwnWords(_ layout: RoomOwnLayout, mine: Bool = false) -> Bool {
        let bare = layout.name.replacingOccurrences(of: " [0-9]+$", with: "", options: .regularExpression)
        return bare != newName && bare != suggested(layout, mine: mine)
    }

    static func name(_ wanted: String, in list: [RoomOwnLayout], besides id: String? = nil) -> String {
        let taken = list.filter { $0.id != id }.map(\.name)
        let trimmed = wanted.trimmingCharacters(in: .whitespaces)
        let base = trimmed.isEmpty ? newName : trimmed
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    /// Replaces the one with its id, else goes after the last. False: nothing to save.
    @discardableResult
    static func save(_ layout: RoomOwnLayout, in list: inout [RoomOwnLayout]) -> Bool {
        guard layout.canSave else { return false }
        var made = layout
        made.name = name(layout.name, in: list, besides: layout.id)
        if let at = list.firstIndex(where: { $0.id == made.id }) { list[at] = made } else { list.append(made) }
        return true
    }

    static func rename(_ id: String, to wanted: String, in list: inout [RoomOwnLayout]) {
        guard let at = list.firstIndex(where: { $0.id == id }), !wanted.trimmingCharacters(in: .whitespaces).isEmpty
        else { return }
        list[at].name = name(wanted, in: list, besides: id)
    }

    @discardableResult
    static func duplicate(_ id: String, in list: inout [RoomOwnLayout]) -> RoomOwnLayout? {
        guard let source = list.first(where: { $0.id == id }) else { return nil }
        var copy = source
        copy.id = UUID().uuidString
        copy.name = ShotLibrary.copyName(of: source.name, existing: list.map(\.name))
        list.append(copy)
        return copy
    }

    static func delete(_ id: String, in list: inout [RoomOwnLayout]) { list.removeAll { $0.id == id } }

    /// A room picture was removed: no layout draws it any more.
    static func dropPicture(_ key: String, in list: inout [RoomOwnLayout]) {
        for index in list.indices { list[index].parts.removeAll { $0.picture == key } }
    }
}
