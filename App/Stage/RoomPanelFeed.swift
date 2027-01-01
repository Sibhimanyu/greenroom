//
//  RoomPanelFeed.swift
//  Greenroom Rooms
//
//  The list of who is here, the chat, the question and the code to ask as cards an own layout's parts draw (plans/rooms/briefs/day-27-fully-customizable.md,
//  F3). The room hands over what it has; a drawn part asks for a card of its size and gets the newest one made, at
//  once. Cards are made on this class's own queue (`RoomPanelArt`), only when the words or the size change: with no
//  such part in a picture nothing is filtered or drawn.
//
//  Chat: only what was written to everyone (`RoomOpenChat.lines`), no files and none of Greenroom's own lines, as
//  on the audience screen. A message to one person never reaches a card.
//

import AppKit
import CoreImage
import Foundation

final class RoomPanelFeed {
    /// More than any card holds.
    static let lines = 30
    private static let kept = 8

    private struct Size: Hashable { var kind: RoomPanelKind; var width: Int; var height: Int }
    private struct Words: Equatable { var lines: [RoomPanelLine] = []; var question: RoomPanelQuestion?; var join: StageCards.Join?; var people: [RoomPanelPerson] = [] }
    private struct Card {
        var revision: Int
        var words: Words
        var image: CIImage?
        var used: Int
        /// The audience screen\u{2019}s chat alone: its messages as pieces, and how they are moving.
        var pieces: [String: CIImage] = [:]
        var flow = RoomChatFlow()
        var area = CGRect.zero
        /// A new number each time the card is made.
        var serial = 0
    }

    /// What `image` would give for this part, without composing it: equal means the same pixels.
    struct Stamp: Equatable { var serial = 0; var placed: [RoomChatFlow.Placed] = [] }

    func stamp(_ kind: RoomPanelKind, size: CGSize, host: String) -> Stamp {
        _ = image(kind, size: size, host: host)
        lock.lock(); defer { lock.unlock() }
        let key = Size(kind: kind, width: Int(size.width.rounded()), height: Int(size.height.rounded()))
        guard !nothing(kind), let card = cards[key]
                ?? cards.filter({ $0.key.kind == kind }).max(by: { $0.value.used < $1.value.used })?.value else { return Stamp() }
        return Stamp(serial: card.serial, placed: card.pieces.isEmpty ? [] : card.flow.frame(at: clock()))
    }

    /// The audience screen\u{2019}s feed: a new message arrives with motion (`RoomChatFlow`). Nobody else\u{2019}s does.
    var arrives = false
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Under `lock`: the chat was shown with nothing in it, so the first message comes in.
    private var wasEmpty = false

    /// The audience\u{2019}s chat card of this size is not the recording\u{2019}s plain one: it has bubbles. Also gets it made.
    func chatParts(size: CGSize, host: String) -> Bool {
        _ = image(.chat, size: size, host: host)
        return arrives && hasLines
    }

    private var hasLines: Bool { lock.lock(); defer { lock.unlock() }; return !chat.isEmpty }

    /// Under `lock`: the layout\u{2019}s own ground is the sand (the audience screen).
    private var onSand = true
    func set(onSand: Bool) { lock.lock(); defer { lock.unlock() }; self.onSand = onSand }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "greenroom.room.panels", qos: .userInitiated)

    /// The audience screen\u{2019}s cards alone have people\u{2019}s circles; a recording\u{2019}s never do.
    private let faces: Bool
    init(faces: Bool = false) { self.faces = faces }

    // All under `lock`.
    private var picturesSeen = 0
    private var chat: [RoomChatLine] = []
    private var question: RoomPanelQuestion?
    /// Nil while questions are off: no code is drawn.
    private var join: StageCards.Join?
    private var people: [RoomPanelPerson] = []
    private var names = RoomNameList()
    private var colours = RoomPersonColours()
    private var revisions: [RoomPanelKind: Int] = [:]
    private var cards: [Size: Card] = [:]
    /// One card of a kind is made at a time, so a part being dragged cannot queue a hundred.
    private var making: Set<RoomPanelKind> = []
    private var asked = 0
    /// Cleared: a card still being made belongs to the room before.
    private var room = 0
    private var made = 0
    private var serials = 0

    /// How many cards were drawn (the tests').
    var drawn: Int { lock.lock(); defer { lock.unlock() }; return made }

    /// Waits for the card being made (the tests').
    func settle() { queue.sync {} }

    /// Any thread.
    func set(chat: [RoomChatLine], question: RoomPanelQuestion?, colours: RoomPersonColours, join: StageCards.Join? = nil) {
        lock.lock(); defer { lock.unlock() }
        self.colours = colours
        if join != self.join {
            self.join = join
            revisions[.code, default: 0] += 1
            if join == nil { cards = cards.filter { $0.key.kind != .code } }
        }
        if chat != self.chat {
            self.chat = chat
            revisions[.chat, default: 0] += 1
        }
        if arrives, chat.isEmpty { wasEmpty = true; cards = cards.filter { $0.key.kind != .chat } }
        if question != self.question {
            self.question = question
            revisions[.question, default: 0] += 1
            if question == nil { cards = cards.filter { $0.key.kind != .question } }
        }
    }

    /// Who is here, for the list. Any thread.
    func set(people: [RoomPanelPerson]) {
        lock.lock(); defer { lock.unlock() }
        guard people != self.people else { return }
        self.people = people
        revisions[.list, default: 0] += 1
        if people.isEmpty { cards = cards.filter { $0.key.kind != .list } }
    }

    /// Whose sound is on now, by picture id: they go to the top of the list. Cheap enough for every frame.
    func heard(_ pictures: Set<UInt32>, at now: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        let ids = Set(people.filter { $0.picture.map(pictures.contains) == true }.map(\.id))
        if names.heard(ids, at: now) { revisions[.list, default: 0] += 1 }
    }

    /// The room closed: nothing of it is kept.
    func clear() {
        lock.lock(); defer { lock.unlock() }
        chat = []; question = nil; join = nil; people = []; names = RoomNameList(); cards = [:]; revisions = [:]; making = []
        room += 1
        wasEmpty = false
    }

    /// Whether there is a made card of this kind to show.
    func isShowing(_ kind: RoomPanelKind) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cards.contains { $0.key.kind == kind && $0.value.image != nil }
    }

    /// The card for a part of `size` picture pixels, or nil with nothing to show. Never draws here: a card out of
    /// date is made on this feed's queue, and until then the last one stands. `host`: your name on your own lines.
    func image(_ kind: RoomPanelKind, size: CGSize, host: String) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        if nothing(kind) { return nil }
        // A picture that came since the chat was drawn.
        if faces, kind == .chat, RoomFaceShelf.shared.revision != picturesSeen {
            picturesSeen = RoomFaceShelf.shared.revision
            revisions[.chat, default: 0] += 1
        }
        let key = Size(kind: kind, width: Int(size.width.rounded()), height: Int(size.height.rounded()))
        guard key.width > 0, key.height > 0 else { return nil }
        let revision = revisions[kind] ?? 0
        asked += 1
        cards[key]?.used = asked
        let card = cards[key]
        if card?.revision != revision, !making.contains(kind) {
            making.insert(kind)
            let room = self.room
            queue.async { [self] in make(key, host: host, room: room) }
        }
        if let card { return shown(card) }
        // A new size: the newest card of its kind, stretched, until its own is made.
        return cards.filter { $0.key.kind == kind }.max { $0.value.used < $1.value.used }.flatMap { shown($0.value) }
    }

    /// Under `lock`. The messages where they are now, on the card\u{2019}s sand.
    private func shown(_ card: Card) -> CIImage? {
        guard !card.pieces.isEmpty, let whole = card.image?.extent else { return card.image }
        return RoomChatFlow.compose(card.flow.frame(at: clock()), card.pieces, area: card.area, card: whole, band: card.area.minY,
                                    over: CIImage(color: CIColor(cgColor: RoomPanelArt.chatGround(onSand: onSand))).cropped(to: whole))
    }

    /// Under `lock`.
    private func nothing(_ kind: RoomPanelKind) -> Bool {
        switch kind {
        case .list: return people.isEmpty
        case .chat: return chat.isEmpty
        case .question: return question == nil
        case .code: return join == nil
        }
    }

    private func make(_ key: Size, host: String, room: Int) {
        lock.lock()
        guard room == self.room else { lock.unlock(); return }
        let revision = revisions[key.kind] ?? 0
        let chat = self.chat, question = self.question, join = self.join
        let people = self.people, names = self.names
        var colours = self.colours
        let before = cards[key], empty = wasEmpty
        lock.unlock()

        var words = Words()
        switch key.kind {
        case .list: words.people = Self.named(people, host: host, names: names)
        // Only the audience screen\u{2019}s feed has messages that arrive, and only it says what a reply answers.
        case .chat: words.lines = Self.open(chat, host: host, colours: &colours, faces: faces, quotes: arrives)
        case .question: words.question = question
        case .code: words.join = join
        }
        let size = CGSize(width: key.width, height: key.height)
        var image = before?.image
        var moved = before
        let changed = before?.words != words
        if changed {
            let art: CGImage?
            switch key.kind {
            case .list: art = RoomPanelArt.list(words.people, size: size)
            case .chat:
                // The audience\u{2019}s are pieces on a ground of their own colour (`shown`); its `image` is only their size.
                art = words.lines.isEmpty || arrives ? nil : RoomPanelArt.chat(words.lines, size: size)
                if arrives { moved = arrived(words.lines, size: size, before: before, empty: empty) }
            case .question: art = words.question.flatMap { RoomPanelArt.question($0, size: size) }
            case .code: art = words.join.flatMap { RoomCodeCard.image($0, in: size) }
            }
            image = art.map { CIImage(cgImage: $0) }
            if key.kind == .chat, arrives, moved?.pieces.isEmpty == false {
                image = CIImage(color: .clear).cropped(to: CGRect(origin: .zero, size: size))
            }
        }

        lock.lock(); defer { lock.unlock() }
        guard room == self.room else { return }
        making.remove(key.kind)
        // Taken down while it was made.
        if key.kind != .chat && nothing(key.kind) { return }
        if changed { made += 1 }
        var card = moved ?? Card(revision: revision, words: words, image: image, used: asked)
        card.revision = revision; card.words = words; card.image = image; card.used = asked
        serials += 1
        card.serial = serials
        cards[key] = card
        if key.kind == .chat { wasEmpty = false }
        while cards.count > Self.kept, let old = cards.min(by: { $0.value.used < $1.value.used }) { cards[old.key] = nil }
    }

    /// The audience\u{2019}s card with these lines on their way. `empty`: it was shown with none, so they arrive.
    private func arrived(_ lines: [RoomPanelLine], size: CGSize, before: Card?, empty: Bool) -> Card {
        var card = before ?? Card(revision: 0, words: Words(), image: nil, used: 0)
        let now = clock()
        if before == nil, empty { card.flow.set([], at: now) }
        guard let made = lines.isEmpty ? nil : RoomPanelArt.chatPieces(lines, size: size) else {
            card.pieces = [:]
            return card
        }
        card.flow.set(made.items, at: now, reduceMotion: reduceMotion())
        // Those on their way out keep their picture until the next change.
        let staying = Set(card.flow.frame(at: now).map(\.id))
        card.pieces = card.pieces.filter { staying.contains($0.key) }
            .merging(made.images.mapValues { CIImage(cgImage: $0) }) { _, new in new }
        card.area = made.area
        return card
    }

    /// The list as it is drawn: your own name, not "You", since others read it.
    static func named(_ people: [RoomPanelPerson], host: String, names: RoomNameList) -> [RoomPanelPerson] {
        let own = host.isEmpty || host == "You" ? "Host" : host
        return names.arranged(people.map { person in
            var person = person
            if person.isYou { person.name = own }
            return person
        })
    }

    /// The newest lines anyone may see.
    static func open(_ chat: [RoomChatLine], host: String, colours: inout RoomPersonColours,
                     faces: Bool = false, quotes: Bool = false) -> [RoomPanelLine] {
        let lines = RoomOpenChat.lines(chat.filter { $0.file == nil && !$0.quiet }).suffix(Self.lines)
        // The audience screen\u{2019}s lines come with your name already (`RoomFaceRules.named`).
        let given = faces ? lines.last { $0.mine && $0.name != "You" }?.name : nil
        return lines.map { line in
            let own = given ?? (host.isEmpty || host == "You" ? "Host" : host)
            let name = line.mine ? (given == nil ? own : line.name) : line.name
            // Named here as their lines are.
            var quoted = quotes ? line.quote.map(RoomChatQuoted.init) : nil
            if quoted?.name == "You" { quoted?.name = own }
            return RoomPanelLine(id: line.id, name: name, text: line.text,
                                 tint: line.mine ? RoomPersonColours.you : colours.tint(for: name),
                                 circle: !faces || name.isEmpty ? nil : RoomPanelCircle(initials: FaceTile.initials(name),
                                                                                       picture: RoomFaceShelf.shared.image(line.face)), mine: line.mine, at: line.at,
                                 quote: quoted.map { q in q.name.map { "\($0): \(q.words)" } ?? q.words },
                                 quoteTint: quoted?.name.map { $0 == own ? RoomPersonColours.you : colours.tint(for: $0) } ?? .oat,
                                 picture: quotes ? line.picture : nil)
        }
    }
}
