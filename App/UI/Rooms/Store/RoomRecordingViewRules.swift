//
//  RoomRecordingViewRules.swift
//  Greenroom Rooms
//
//  A separate recording layout (plans/rooms/briefs/day-5-who-is-shown.md, B and C): what the Recording panel says
//  and offers. Plain values.
//

import CoreGraphics
import Foundation

/// The panel while the recording has a layout of its own; a model without one records your view.
struct RoomRecordingView: Equatable {
    struct Person: Identifiable, Equatable {
        /// The picture's own number.
        var id: UInt32
        var name: String
        var tint: RoomTint = .wheat
        var onScreen = true
    }

    var isOut = false
    /// The panel was closed; the recording keeps its own layout.
    var isHidden = false
    var mode = RoomRecordingMode.auto
    var alwaysIncludeMe = false
    /// Why the picture is as it is.
    var sentence = ""
    /// A screen is shared.
    var screen = false
    /// Everyone but you.
    var people: [Person] = []
    /// The recording\u{2019}s picture is not the one in the room now.
    var differs = false
    /// The room\u{2019}s own layouts: tiles after the ready-made ones.
    var own: [RoomOwnLayout] = []
    /// What is got ready while recording.
    var next = RoomRecordingNextShown()
    /// The layout "Same as audience screen" stands for now. Nil: your view.
    var followed: RoomOwnLayout? = nil
    /// The pick has a screen in it and none is shared yet.
    var waitsForScreen: Bool {
        !screen && (mode == .audience ? followed?.hasScreen == true : mode.needsScreen(in: own.first { $0.mode == mode }))
    }
}

extension RoomModel {
    /// What More says beside "Recording layout".
    var layoutLine: String {
        separate.map { RoomRecordingViewRules.title($0.mode, people: $0.people, own: $0.own) } ?? RoomRecordingViewRules.same
    }

    /// The count down is running and the take will not look like the room: it shows what will be recorded.
    var countsDownToAnotherPicture: Bool { countdown != nil && separate?.differs == true }
}

/// Whether the Recording layout panel is up, as the presses leave it. It never comes up by itself.
struct RoomLayoutPanel: Equatable {
    /// The recording has a layout of its own.
    private(set) var on = false
    /// The panel is up with "Same as my view" chosen.
    private(set) var asked = false
    /// Put away: with a separate layout the picture says so instead.
    private(set) var hidden = false
    /// In its own window, which no card puts away.
    private(set) var isOut = false

    /// There is a panel to draw, beside the picture or in its window.
    var exists: Bool { on || asked }
    /// It is up, so nothing older is waiting to be it.
    var isUp: Bool { exists && !hidden }

    /// Opened from More or Record\u{2019}s arrow. Changes nothing about the recording.
    mutating func ask() {
        hidden = false
        if !on { asked = true }
    }

    /// Its X.
    mutating func close() {
        hidden = true
        asked = false
    }

    /// Another panel was asked for.
    mutating func putAway() {
        if !isOut { close() }
    }

    mutating func popOut() {
        ask()
        isOut = true
    }

    /// Its window went. The panel is beside the picture again, unless it was closed.
    mutating func windowGone() { isOut = false }

    /// "Separate" or "Same as my view". A panel that is up stays; one that is away stays away.
    mutating func set(separate: Bool) {
        guard separate != on else { return }
        let wasUp = isUp
        on = separate
        asked = !separate && wasUp
        hidden = !wasUp
    }
}

/// Puts a room’s kept layout back once a visit, and only when the engine has the room: it drops a layout
/// given to it before that.
struct RoomLayoutRestore: Equatable {
    private var room: UUID?

    mutating func due(_ id: UUID, engineHasRoom: Bool) -> Bool {
        guard engineHasRoom else { room = nil; return false }
        guard room != id else { return false }
        room = id
        return true
    }
}

enum RoomRecordingViewRules {
    /// The row in More and in Record\u{2019}s arrow: it opens the panel.
    static let menuRow = "Recording layout"
    /// The panel\u{2019}s title, and the layout editor\u{2019}s for the recording.
    static let panelTitle = "Recording"
    static let same = "Same as my view"
    static let separate = "Separate"
    /// The one button while your view is recorded, and the way back once a layout is.
    static let choose = "Choose a layout"
    static let backToSame = "Use my view"
    static let notOnScreen = "not on screen"
    static let includeMe = "Always include me"
    static let sameSentence = "What you see is recorded."
    static let noLayouts = "Layouts differ once a screen or another person is there."
    static let differentNow = "Recording a different layout"
    static let differentNext = "Will record a different layout"
    /// As wide as the docked panel: narrower, two layouts\u{2019} names do not stand in a row.
    static let windowSize = CGSize(width: 368, height: 680)
    static let windowSmallest = CGSize(width: 300, height: 520)

    static let onePerson = RoomRecordingNext.onePerson
    static let editCopy = "Edit a copy"

    /// Not the one the editor has up: its Save would bring a deleted one back, or put the old name back.
    static func canRenameOrDelete(_ id: String, editing: String?) -> Bool { id != editing }
    /// The line under the picture. With your own layout the picture does differ, alone or not.
    static func saysNoLayouts(alone: Bool, waits: Bool, chosen: RoomRecordingMode?) -> Bool {
        if case .own = chosen { return false }
        return alone && !waits
    }

    /// One drawn choice. "Pick a person" is a button of its own.
    struct Card: Identifiable, Equatable {
        var mode: RoomRecordingMode
        var title: String
        var tiles: [Tile]
        /// Never the title: a layout of the room\u{2019}s own may be named as a ready-made one is.
        var id: String {
            if case .own(let id) = mode { return "own-\(id)" }
            return title
        }
    }

    /// A rectangle of a small drawing, in parts of it.
    struct Tile: Equatable {
        var rect: CGRect
        var tint: RoomTint = .wheat
        var isScreen = false
        var shape = LayerShape.rounded
        /// Not a rectangle: the mark for Auto, over the whole drawing.
        var isAuto = false
        /// The Recording panel, on a screen of yours.
        var isPanel = false
        /// A picture part: the picture\u{2019}s key, drawn in its place ("" names none). Nil: a part of another kind.
        var picture: String? = nil
        /// The whole picture shows inside the tile; off: it fills it, cropped.
        var whole = false
        /// Its layout\u{2019}s own colour (`RoomGround`), the same on every tile of it.
        var ground: String? = nil
    }

    private static func tile(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ tint: RoomTint = .wheat,
                             screen: Bool = false) -> Tile {
        Tile(rect: CGRect(x: x, y: y, width: w, height: h), tint: tint, isScreen: screen)
    }

    /// Screen + speaker only while there is a screen. No drawing has a fixed place for you.
    static func cards(screen: Bool) -> [Card] {
        let tints = RoomTint.allCases
        func tint(_ i: Int) -> RoomTint { tints[i % tints.count] }
        var cards = [
            Card(mode: .auto, title: "Auto", tiles: autoDrawing),
            Card(mode: .activeSpeaker, title: "Active speaker",
                 tiles: [tile(0.03, 0.08, 0.70, 0.84, tint(1))] + (0..<3).map {
                     tile(0.76, 0.08 + CGFloat($0) * 0.29, 0.21, 0.26, tint($0 + 2))
                 }),
        ]
        if screen {
            cards.append(Card(mode: .screenAndSpeaker, title: "Screen + speaker",
                              tiles: [tile(0.03, 0.08, 0.65, 0.84, screen: true), tile(0.71, 0.31, 0.26, 0.38, tint(1))]))
        }
        cards.append(Card(mode: .sideBySide, title: "Side by side",
                          tiles: [tile(0.03, 0.08, 0.46, 0.58, tint(1)), tile(0.51, 0.08, 0.46, 0.58, tint(2))] + (0..<3).map {
                              tile(0.27 + CGFloat($0) * 0.16, 0.70, 0.14, 0.22, tint($0 + 3))
                          }))
        cards.append(Card(mode: .everyone, title: "Gallery", tiles: (0..<9).map {
            tile(0.03 + CGFloat($0 % 3) * 0.318, 0.06 + CGFloat($0 / 3) * 0.30, 0.304, 0.28, tint($0))
        }))
        return cards
    }

    /// Auto changes with what is there, so no arrangement is drawn for it: its own mark (`RoomsLayoutDrawing`).
    static let autoDrawing = [Tile(rect: CGRect(x: 0, y: 0, width: 1, height: 1), tint: .honey, isAuto: true)]

    /// Every layout in the order it is shown: Auto, the room\u{2019}s own, then the other ready-made ones.
    static func inOrder(_ ready: [Card], own: [Card]) -> [Card] {
        let first = ready.filter { $0.mode == .auto } + ready.filter { $0.mode == .audience }
        return first + ready.filter { $0.mode != .auto && $0.mode != .audience } + own
    }

    /// "Screen only" and "Just me", after the ready-made ones.
    static func soloCards() -> [Card] {
        [Card(mode: .screenOnly, title: "Screen only", tiles: [tile(0.04, 0.06, 0.92, 0.88, screen: true)]),
         Card(mode: .justMe, title: "Just me", tiles: [tile(0.04, 0.06, 0.92, 0.88, .honey)])]
    }

    static let personDrawing = [tile(0.25, 0.12, 0.5, 0.76, .terracotta)]

    /// A layout of the room\u{2019}s own, drawn from its parts.
    /// `mine`: it is for a screen of yours, where the screen\u{2019}s place is the Recording panel.
    static func card(_ layout: RoomOwnLayout, mine: Bool = false) -> Card {
        let tiles = layout.parts.compactMap { part -> Tile? in
            guard let role = part.known else { return nil }
            let tint: RoomTint
            switch role {
            case .me, .screen: tint = .wheat
            case .second: tint = .oat
            case .talking: tint = .terracotta
            case .next: tint = .honey
            case .everyone, .picture: tint = .sage
            case .list: tint = .wheat
            case .chat: tint = .oat
            case .question: tint = .honey
            case .code: tint = .oat
            }
            var made = tile(part.rect.x, part.rect.y, part.rect.w, part.rect.h, tint, screen: role == .screen && !mine)
            made.isPanel = role == .screen && mine
            made.shape = part.drawnShape
            if role == .picture { (made.picture, made.whole) = (part.picture ?? "", part.whole) }
            made.ground = layout.ground
            return made
        }
        return Card(mode: layout.mode, title: layout.name, tiles: tiles)
    }

    /// The switch under the tiles. An own layout holds what it holds, and "Just me" is you already.
    static func offersIncludeMe(_ facts: Facts, mode: RoomRecordingMode?, on: Bool) -> Bool {
        if case .own = mode { return false }
        return on || (!facts.alone && mode != .justMe)
    }

    /// Who is here and what is shared: what the offered layouts depend on.
    struct Facts: Equatable {
        /// Everyone but you.
        var others = 0
        var screen = false
        /// Only you, and nothing shared: every layout is the same picture.
        var alone: Bool { others == 0 && !screen }

        static func of(_ m: RoomModel) -> Facts {
            let view = m.recordingLayoutPanel
            return Facts(others: max(view?.people.count ?? 0, m.onStage.filter { !$0.isYou }.count),
                         screen: view?.screen == true || m.sharer != nil || m.iAmSharing)
        }
    }

    struct Offer: Equatable {
        var cards: [Card] = []
        /// The "Pick a person" button, which opens the people to pick from.
        var person = false
        /// The room\u{2019}s own, after the ready-made ones.
        var own: [Card] = []
        /// "Same as my view / Separate".
        var choice = false
        /// The layouts\u{2019} cells.
        var cells: Int { cards.count + (person ? 1 : 0) + own.count }
    }

    /// Only the layouts that would give a different picture with who is here and what is shared (`RoomAuto`).
    /// Alone with nothing shared, none but the room\u{2019}s own. `chosen` is a separate layout that is on: it stays, so
    /// it can be turned off. "Same as my view / Separate" is always there: the room keeps it, alone or not.
    static func offer(_ facts: Facts, chosen: RoomRecordingMode?, own: [RoomOwnLayout] = [], people: Int = 0,
                      audience: [Tile]? = nil) -> Offer {
        let any = !facts.alone
        let all = cards(screen: facts.screen || chosen == .screenAndSpeaker) + soloCards()
        var cards = all.filter { card in
            if card.mode == chosen { return true }
            switch card.mode {
            case .auto: return any
            case .activeSpeaker: return facts.others >= 1
            // Alone, the screen with its speaker is Auto\u{2019}s own picture.
            case .screenAndSpeaker: return facts.screen && facts.others >= 1
            // Two, with no screen, stand side by side in Auto already.
            case .sideBySide: return facts.others >= 2 || (facts.others == 1 && facts.screen)
            // Two: the same picture as side by side, or as Auto.
            case .everyone: return facts.others >= 2
            case .screenOnly: return facts.screen
            // Alone, "Just me" differs only from a picture with a screen in it.
            case .justMe: return any
            default: return false
            }
        }
        // "Same as audience screen": `audience` is that screen\u{2019}s drawing, given while the room has one.
        if audience != nil || chosen == .audience {
            cards.insert(Card(mode: .audience, title: RoomAudienceLayouts.sameAsAudience, tiles: audience ?? []),
                         at: min(1, cards.count))
        }
        var onPerson = false
        if case .person = chosen { onPerson = true }
        return Offer(cards: cards, person: people > 0 || onPerson, own: RoomAudienceLayouts.forRecording(own).map { card($0) }, choice: true)
    }

    /// What the chosen one is called beside the sentence.
    static func title(_ mode: RoomRecordingMode, people: [RoomRecordingView.Person], own: [RoomOwnLayout] = []) -> String {
        switch mode {
        case .own(let id): return own.first { $0.id == id }?.name ?? RoomOwnRules.newName
        case .auto: return "Auto"
        case .audience: return RoomAudienceLayouts.sameAsAudience
        case .activeSpeaker: return "Active speaker"
        case .screenAndSpeaker: return "Screen + speaker"
        case .sideBySide: return "Side by side"
        case .everyone: return "Gallery"
        case .screenOnly: return "Screen only"
        case .justMe: return "Just me"
        case .person(let id): return people.first { $0.id == id }?.name ?? onePerson
        }
    }
}
