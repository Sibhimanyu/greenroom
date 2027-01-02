//
//  RoomDisplaysRules.swift
//  Greenroom Rooms
//
//  Displays, by device (day 27), each given one of the room\u{2019}s screens (day 28): the words, a card for each display and each
//  presenter\u{2019}s laptop, what a press on a laptop\u{2019}s does, and when Displays is on the toolbar. Pure.
//

import Foundation

enum RoomDisplaysRules {
    static let title = "Displays"
    static let audience = "Audience screen"
    /// The two headings. "Just me" is only ever the camera view; a display is called by its own name.
    static let audienceHeading = "Audience"
    static let privateHeading = "My screen"
    static let audienceLine = "Everyone in the room sees it"
    static let privateLine = "Only you see it"
    static let privateFoot = "Only you see it. Never in a recording."
    /// A laptop\u{2019}s choices.
    static let nothing = "Nothing"

    // The question.
    static let question = "What is this display?"
    /// Several in a row: the display's own number, so the second never reads as the first again.
    static func question(_ ask: DisplayAsk) -> String {
        guard ask.at != nil, let number = ask.number else { return question }
        return "What is display \(number)?"
    }
    /// What VoiceOver says of a display's number, with its name where that is not said beside it.
    static func mark(_ number: Int, name: String? = nil) -> String {
        ["Display \(number)", name].compactMap { $0 }.joined(separator: ", ")
    }
    static let showIt = "Show it"
    static let somethingElse = "Something else"
    static let choose = "Choose"
    static let askLater = "Ask me later"
    static let pluggedIn = "is plugged in"

    // The panel and Room settings.
    static let change = "Change"
    static let editLayout = "Edit layout"
    static let remembered = "Remembered"
    static let notHere = "Not plugged in"
    static let forget = "Forget"
    static let empty = "Plug in a display and Greenroom asks what it should show."
    static let leftAlone = "Left as it is"
    static let notChosen = "Not chosen yet"
    static let onLaptopLine = "The audience sees the screen of that laptop."
    /// The laptop the room keeps the audience screen for, before anyone has joined with one.
    static let anyLaptop = "Presenter\u{2019}s laptop"
    static let expectedLine = "Remembered. The audience screen opens here when a presenter joins."
    static let useMyMac = "Use My Mac"
    static let screenControls = "Audience screen controls"

    static let own = "Your own"

    static func sameAs(_ name: String) -> String { "Same as \(name)" }

    /// Under each display of the row on the card.
    static func turn(_ turn: DisplayTurn, asked: String, in screens: [RoomMyScreen]) -> String {
        if turn.id == asked { return "Choose below" }
        if turn.show != nil { return screenTitle(turn.show, turn.role, in: screens) }
        return turn.putOff ? "Not now" : "Next"
    }

    /// The layout\u{2019}s own name.
    static func layoutName(_ show: DisplayShow, own layouts: [RoomOwnLayout]) -> String {
        switch show {
        case .nothing: return leftAlone
        case .audience(let word):
            return RoomAudienceLayouts.title(RoomAudienceLayout(word: word) ?? .room, own: layouts)
        case .mine(let pieces, let id):
            if let id, let layout = layouts.first(where: { $0.id == id }) { return layout.name }
            return RoomMinePreset.matching(pieces)?.title ?? (pieces.isEmpty ? "Nothing yet" : own)
        }
    }

    /// Nil for one left alone: nobody sees anything of Greenroom\u{2019}s on it.
    static func who(_ show: DisplayShow) -> String? {
        switch show {
        case .audience: return audienceLine
        case .mine: return privateLine
        case .nothing: return nil
        }
    }

    /// Room settings\u{2019} one row: what the room remembers, in a line.
    static func settingsLine(_ setup: RoomSetup) -> String { settingsLine(setup.displaysKnown) }

    static func settingsLine(_ known: [DisplayKnown]) -> String {
        switch known.count {
        case 0: return "Asks when you plug one in"
        case 1: return "\(known[0].name) remembered"
        default: return "\(known.count) displays remembered"
        }
    }

    /// A presenter\u{2019}s laptop has the screen, or it has just come off one: none of this Mac\u{2019}s shows the audience.
    static func laptopHasIt(_ audience: RoomAudience) -> Bool {
        audience.laptop.map { $0.live != nil || $0.lost != nil } ?? false
    }

    // MARK: Used or only shown

    static let privateUse = "Only you see this. You can click and type in it."
    static let audienceUse = "Everyone sees this. It only shows, nothing can be clicked."

    /// Whether what is on a display can be used. Nil: left alone.
    static func useLine(_ show: DisplayShow) -> String? {
        switch show {
        case .mine: return privateUse
        case .audience: return audienceUse
        case .nothing: return nil
        }
    }

    /// A closed room\u{2019}s audience displays all show the one layout it has now, whatever each was given last.
    static func onePicture(_ known: [DisplayKnown], layout word: String) -> [DisplayKnown] {
        known.map { display in
            var out = display
            if display.show.use == .audience { out.show = .audience(layout: word) }
            return out
        }
    }

    // MARK: Cards

    /// The displays that are here: those the room knows, then any plugged in that it has no answer for (put off
    /// with the X). The one being asked about has no card: a question is asked in one place.
    static func here(_ known: [DisplayKnown], plugged: [RoomAudienceDisplay], asking: String?) -> [RoomDisplayCard] {
        var out = known.filter { $0.isHere && $0.id != asking }
            .map { card in RoomDisplayCard(place: .display(card.id), name: card.name, show: card.show, isHere: true,
                                          role: card.given, number: plugged.first { $0.id == card.id }?.number) }
        out += plugged.filter { display in display.id != asking && !known.contains { $0.id == display.id } }
            .map { RoomDisplayCard(place: .display($0.id), name: $0.short ?? $0.name, isHere: true, number: $0.number) }
        return out
    }

    static func away(_ known: [DisplayKnown], asking: String?) -> [RoomDisplayCard] {
        known.filter { !$0.isHere && $0.id != asking }
            .map { RoomDisplayCard(place: .display($0.id), name: $0.name, show: $0.show, role: $0.given) }
    }

    /// The model in: what is here, the presenters\u{2019} laptops, and what is remembered. Displays of one name are 1, 2.
    static func lists(_ known: [DisplayKnown], plugged: [RoomAudienceDisplay], asking: String?)
        -> (here: [RoomDisplayCard], away: [RoomDisplayCard]) {
        var first = here(known, plugged: plugged, asking: asking), second = away(known, asking: asking)
        let names = numbered((first + second).map(\.name))
        for index in first.indices { first[index].name = names[index] }
        for index in second.indices { second[index].name = names[first.count + index] }
        return (first, second)
    }

    /// `remembered`: the room keeps the audience screen for a presenter\u{2019}s laptop. Said before one is here, so what
    /// happens when they join is no surprise, and can be called off.
    static func laptopCards(_ audience: RoomAudience, remembered: Bool = false) -> [RoomDisplayCard] {
        guard let panel = audience.laptop else {
            return remembered ? [RoomDisplayCard(place: .expectedLaptop, name: anyLaptop, choices: [.audience, .nothing],
                                                 chosen: .audience, line: expectedLine)] : []
        }
        var out: [RoomDisplayCard] = panel.rows.compactMap { row in
            guard let slot = row.slot else { return nil }
            var card = RoomDisplayCard(place: .laptop(slot), name: row.title, choices: [.audience, .nothing],
                                       chosen: row.selected ? .audience : .nothing)
            if row.hidden { card.line = RoomLaptopWords.screenHidden }
            if row.reconnecting { card.line = row.detail }
            guard row.selected, !row.reconnecting else { return card }
            if let lost = panel.lost {
                card.line = lost
                card.takeBack = true
            } else if let name = panel.waiting {
                card.line = row.detail
                card.remind = name
            } else if panel.live != nil {
                card.line = row.hidden ? RoomLaptopWords.screenHidden : row.click ? row.detail : onLaptopLine
                // Beside the slides there it is the chat alone.
                if audience.offered.contains(.chat) {
                    card.chat = audience.lit.contains(.chat) || audience.waiting.contains(.chat)
                }
            }
            return card
        }
        // It left with the screen: said on a card of its own, with the way back.
        if let lost = panel.lost, let name = panel.lostName, !panel.rows.contains(where: { $0.slot != nil && $0.selected }) {
            out.append(RoomDisplayCard(place: .goneLaptop, name: RoomLaptopWords.laptop(name), line: lost, takeBack: true))
        }
        return out
    }

    /// Displays of one name are 1, 2.
    static func numbered(_ names: [String]) -> [String] {
        var seen: [String: Int] = [:]
        return names.map { name in
            guard names.filter({ $0 == name }).count > 1 else { return name }
            seen[name, default: 0] += 1
            return "\(name) \(seen[name] ?? 1)"
        }
    }

    /// A press on a laptop\u{2019}s card in, what is to be done out.
    static func press(_ choice: RoomDisplayChoice, on card: RoomDisplayCard,
                      _ audience: RoomAudience) -> [RoomDisplaySend] {
        if card.place == .expectedLaptop { return choice == .nothing ? [.laptop(nil)] : [] }
        guard case .laptop(let slot) = card.place, choice != card.chosen else { return [] }
        if choice == .audience { return [.laptop(slot)] }
        // Waiting is called off; showing, or lost, is turned off for good.
        return [audience.laptop?.waiting != nil ? .laptop(nil) : .turnOffLaptop]
    }
}

enum RoomDisplayChoice: CaseIterable {
    case audience, nothing

    var title: String { self == .audience ? RoomDisplaysRules.audienceHeading : RoomDisplaysRules.nothing }
}

/// One display, or one presenter\u{2019}s laptop.
struct RoomDisplayCard: Equatable, Identifiable {
    enum Place: Hashable { case display(String), laptop(Int), goneLaptop, expectedLaptop }
    var place: Place
    var name: String
    /// What a display shows; nil for one with no answer yet.
    var show: DisplayShow? = nil
    var isHere = false
    /// Which screen it is.
    var role: RoomScreenRole? = nil
    /// A laptop\u{2019}s.
    var choices: [RoomDisplayChoice] = []
    var chosen = RoomDisplayChoice.nothing
    var line: String? = nil
    /// Who is waited for.
    var remind: String? = nil
    /// "Use My Mac": it came off their laptop.
    var takeBack = false
    /// The chat beside their slides, where there is some.
    var chat: Bool? = nil
    /// A display that is here has one.
    var number: Int? = nil
    var id: Place { place }

    var isLaptop: Bool {
        switch place {
        case .laptop, .goneLaptop, .expectedLaptop: return true
        case .display: return false
        }
    }
    var displayID: String? { if case .display(let id) = place { return id }; return nil }
}

enum RoomDisplaySend: Equatable {
    /// nil: this Mac, and Cancel.
    case laptop(Int?)
    case turnOffLaptop
}

/// My display\u{2019}s ready-made layouts. Each is a set of pieces, which is what the room keeps.
enum RoomMinePreset: String, CaseIterable {
    case galleryChat, gallery, speakerChat, chatQuestions, recordingChat

    var pieces: [SecondPiece] {
        switch self {
        case .galleryChat: return [.everyone, .chat]
        case .gallery: return [.everyone]
        case .speakerChat: return [.speaker, .chat]
        case .chatQuestions: return [.questions, .chat]
        case .recordingChat: return [.recording, .chat]
        }
    }

    var title: String {
        switch self {
        case .galleryChat: return "Gallery + chat"
        case .gallery: return "Gallery"
        case .speakerChat: return "Speaker + chat"
        case .chatQuestions: return "Chat + questions"
        case .recordingChat: return "Recording + chat"
        }
    }

    static func matching(_ pieces: [SecondPiece]) -> RoomMinePreset? {
        allCases.first { Set($0.pieces) == Set(pieces) }
    }

    /// "Chat + questions" only with questions on, or while it is the one chosen.
    static func offered(questions: Bool, pieces: [SecondPiece]) -> [RoomMinePreset] {
        allCases.filter { $0 != .chatQuestions || questions || matching(pieces) == $0 }
    }
}

/// A layout of the room\u{2019}s own on My display: the parts it can draw there, at the places they were given.
enum RoomMineLayouts {
    static let roles: [RoomLayoutRole] = [.everyone, .talking, .screen, .list, .chat, .question]

    static func piece(_ role: RoomLayoutRole) -> SecondPiece? {
        switch role {
        case .everyone: return .everyone
        case .talking: return .speaker
        case .screen: return .recording
        case .list: return .list
        case .chat: return .chat
        case .question: return .questions
        case .me, .second, .next, .code, .picture: return nil
        }
    }

    static func role(_ piece: SecondPiece) -> RoomLayoutRole {
        switch piece {
        case .everyone: return .everyone
        case .speaker: return .talking
        case .recording: return .screen
        case .list: return .list
        case .chat: return .chat
        case .questions: return .question
        }
    }

    /// "Screen" is the recording\u{2019}s panel here, and the questions are all of them, not the one put up.
    static func title(_ role: RoomLayoutRole) -> String {
        role == .screen ? "Recording" : role == .question ? "Questions" : role.title
    }

    static func pieces(_ layout: RoomOwnLayout) -> [SecondPiece] {
        let has = Set(layout.parts.compactMap { $0.known.flatMap(piece) })
        return SecondPiece.allCases.filter(has.contains)
    }

    /// The one on My display. None once it is deleted, or the pieces were chosen another way since.
    static func chosen(_ setup: RoomSetup?) -> RoomOwnLayout? {
        guard let setup, let layout = setup.ownLayouts.first(where: { $0.id == setup.mineLayout }) else { return nil }
        let pieces = pieces(layout)
        return !pieces.isEmpty && Set(pieces) == Set(setup.uses?.pieces ?? SecondPiece.first) ? layout : nil
    }

    /// Where each piece goes, leaving the screen\u{2019}s margins and the strip its button has.
    static func places(_ layout: RoomOwnLayout, in size: CGSize) -> [SecondPiece: CGRect] {
        let margin = SecondDisplayLayout.margin, inset = SecondDisplayLayout.gap / 2
        let area = CGRect(x: margin - inset, y: margin - inset, width: max(0, size.width - (margin - inset) * 2),
                          height: max(0, size.height - margin - SecondDisplayLayout.strip + inset * 2))
        var out: [SecondPiece: CGRect] = [:]
        for part in layout.parts {
            guard let piece = part.known.flatMap(piece), out[piece] == nil else { continue }
            let r = part.rect
            out[piece] = CGRect(x: area.minX + r.x * area.width, y: area.minY + r.y * area.height,
                                width: r.w * area.width, height: r.h * area.height).insetBy(dx: inset, dy: inset)
        }
        return out
    }

    /// A tile of one of your screens: ready-made first, then the room\u{2019}s own.
    struct Card: Equatable, Identifiable {
        /// Nil: one of the room\u{2019}s own, `own`.
        var preset: RoomMinePreset? = nil
        var own: String? = nil
        var title: String
        var pieces: [SecondPiece]
        var chosen: Bool
        var id: String { preset?.rawValue ?? own ?? "" }
    }

    static func cards(_ screen: RoomMyScreen, own layouts: [RoomOwnLayout], questions: Bool) -> [Card] {
        // An own one is marked only while the screen still has its pieces.
        let kept = layouts.first { $0.id == screen.own && Set(pieces($0)) == Set(screen.pieces) && !screen.pieces.isEmpty }
        let ready = RoomMinePreset.offered(questions: questions, pieces: screen.pieces).map { preset in
            Card(preset: preset, title: preset.title, pieces: preset.pieces,
                 chosen: kept == nil && RoomMinePreset.matching(screen.pieces) == preset)
        }
        return ready + layouts.compactMap { layout in
            let has = pieces(layout)
            return has.isEmpty ? nil : Card(own: layout.id, title: layout.name, pieces: has, chosen: kept?.id == layout.id)
        }
    }

    /// The editor for My display: a kept one, or a new one that starts as what is on it now.
    /// `pieces`: what the display asked about has; nil for the room\u{2019}s. `shape`: that display\u{2019}s.
    static func request(_ kept: RoomOwnLayout?, room: UUID, setup: RoomSetup, fromSettings: Bool = false,
                        pieces: [SecondPiece]? = nil, copying: String? = nil,
                        shape: CGFloat = 16.0 / 9) -> RoomLayoutEditRequest {
        let layout: RoomOwnLayout
        if let kept {
            layout = kept
        } else {
            let size = RoomStageLook.page(shape: Double(shape))
            let shown = pieces ?? setup.uses?.pieces ?? SecondPiece.first
            let places = SecondDisplayLayout.arrange(shown, in: size).places
            var made = RoomOwnLayout(name: RoomOwnRules.newName, parts: shown.compactMap { piece in
                places[piece].map {
                    RoomLayoutPart(role: role(piece), rect: UnitRect(x: $0.minX / size.width, y: $0.minY / size.height,
                                                                    w: $0.width / size.width, h: $0.height / size.height))
                }
            })
            let name = copying.map { "\($0) copy" } ?? RoomOwnRules.suggested(made, mine: true) ?? RoomOwnRules.newName
            made.name = RoomOwnRules.name(name, in: setup.ownLayouts)
            layout = made
        }
        return RoomLayoutEditRequest(room: room, layout: layout, isNew: kept == nil, fromSettings: fromSettings,
                                     place: .mine, shape: shape)
    }
}

extension RoomLayoutEditRequest {
    /// In an empty picture.
    var nothingYet: String {
        forMine ? "Add something to see." : forAudience || forPicture ? "Add something to show." : "Add something to record."
    }

    /// Under the heading; a recording\u{2019}s layout needs none.
    var useLine: String? {
        forMine ? RoomDisplaysRules.privateUse : forAudience ? RoomDisplaysRules.audienceUse : nil
    }

    /// The line beside Cancel, in the words of the place\u{2019}s own title: the display\u{2019}s name where one was asked
    /// about, else whose layout this is.
    var heading: String {
        switch place {
        case .recording: return RoomRecordingViewRules.panelTitle
        case .participants: return RoomPictureLayout.heading
        case .audience: return display ?? RoomDisplaysRules.audience
        case .mine: return display ?? RoomDisplaysRules.privateHeading
        }
    }
}

extension RoomModel {
    /// On the toolbar only while an extra screen is there or one is on. More always has it.
    var offersDisplaysButton: Bool {
        guard let audience else { return false }
        return !audience.displays.isEmpty || audience.isOn || audience.peopleDisplayID != nil || audience.laptop?.live != nil
    }

    /// More\u{2019}s row.
    var displaysLine: String {
        let shown = audience ?? RoomAudience()
        let audienceOn = shown.isOn || shown.laptop?.live != nil
        let mineOn = shown.peopleDisplayID != nil
        if audienceOn && mineOn { return "Both on" }
        if audienceOn { return RoomDisplaysRules.audience }
        if mineOn { return RoomDisplaysRules.privateHeading }
        let setUp = room.setup?.uses?.audience == true || room.setup?.uses?.second == true || room.setup?.laptop != nil
            || room.audienceScreen != nil
        return setUp && shown.displays.isEmpty ? "Ready" : "Off"
    }
}
