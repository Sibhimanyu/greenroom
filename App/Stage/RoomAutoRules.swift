//
//  RoomAutoRules.swift
//  Greenroom Rooms
//
//  Who a room's recording shows (plans/rooms/briefs/day-5-who-is-shown.md, A): from who is here, whose sound is on and
//  whether a screen is shared, the picture's kind and its people, and one sentence saying why. Steady: it waits for a
//  second of talking, changes one person at a time and the layout seldom. The same inputs in the same order give the
//  same pictures. You are treated like everyone else (`SpeakerDwell.owner`). `RoomStageLook.place` gives the places.
//
//  Pure: Foundation only; the tests compile this file as it is.
//

import Foundation

/// A room's picture, before it has places.
struct RoomShowing: Equatable {
    enum Kind: Equatable {
        /// One person fills it.
        case full
        /// An equal place each.
        case grid
        /// One large, the rest at the side.
        case large
        /// Two large side by side, the rest small underneath.
        case pair
        /// The screen, with its people at the side.
        case screen
        /// A layout of the host\u{2019}s own: each part where it was put.
        case own
    }
    var kind: Kind
    /// The large or equal places, in their order.
    var main: [UInt32] = []
    /// The small places, in their order.
    var side: [UInt32] = []
    /// How many more there are than have a place (Everyone).
    var more = 0
    /// An own layout, and who is in each of its parts by the part\u{2019}s id; a part with no entry is not there.
    var layout: RoomOwnLayout? = nil
    var placed: [String: [UInt32]] = [:]
    /// The editor\u{2019}s draft: a part that is not there shows its name.
    var editing = false

    var shown: [UInt32] { main + side }
}

extension RoomRecordingMode {
    /// A layout with a screen in it. With none coming in it waits: the pick stays, and the picture is Auto until then.
    var needsScreen: Bool { self == .screenOnly || self == .screenAndSpeaker }
    /// The same, for a layout of the host\u{2019}s own too.
    func needsScreen(in own: RoomOwnLayout?) -> Bool {
        if case .own = self { return own?.hasScreen == true }
        return needsScreen
    }
}

struct RoomAuto {
    static let waitsForScreen = "Starts when a screen is shared. Until then, people are recorded."

    struct Inputs: Equatable {
        /// Everyone else who is here and not hidden, in the room's order.
        var others: [UInt32] = []
        /// Those of them with the camera off: a Gallery puts them after the rest.
        var cameraOff: Set<UInt32> = []
        /// Whose sound is on right now (you as `SpeakerDwell.owner`).
        var sounding: Set<UInt32> = []
        /// A screen is in the picture, and whose it is (`SpeakerDwell.owner` yours; nil: not known).
        var screen = false
        var sharer: UInt32?
        /// The screen is another laptop\u{2019}s, under this name (`sharer` is nil then).
        var laptop: String?
        var mode = RoomRecordingMode.auto
        /// Adds you as one small place to a picture you are not in.
        var alwaysIncludeMe = false
        /// Other people's names, for the sentence.
        var names: [UInt32: String] = [:]
        /// The layout of `.own`, when the room still has it.
        var own: RoomOwnLayout?
        /// The editor\u{2019}s draft: its parts as they are, waiting for nothing.
        var editing = false
        /// The host\u{2019}s own view: whoever is here is seen, talking or not, and you always are. The recording\u{2019}s
        /// Auto (a layout of its own) keeps to who is talking.
        var showsWhoIsHere = false
        /// The audience screen\u{2019}s own layout: its parts wait for nothing, each empty one having a placeholder.
        var keepsPlaces = false
    }

    struct Result: Equatable {
        var picture: RoomShowing
        var sentence: String
        /// What the pick needed is gone: the mode is Auto again.
        var backToAuto = false
        /// Whose sound is on now and has been for the second it takes: their tiles get the green edge.
        var talking: Set<UInt32> = []
    }

    static let wordSeconds: TimeInterval = 1
    /// A breath inside a sentence does not start the second over.
    static let pause: TimeInterval = 0.5
    static let conversationSeconds: TimeInterval = 20
    static let personEvery: TimeInterval = 2
    static let layoutEvery: TimeInterval = 6
    static let largeEvery: TimeInterval = 4
    static let fallbackSaidFor: TimeInterval = 6
    static let sideSlots = 4
    static let underSlots = 3
    static let everyoneSlots = 9

    private static let me = SpeakerDwell.owner

    private struct Voice {
        var began: TimeInterval
        var heard: TimeInterval
        /// The last time it counted as talking; nil until it has.
        var talked: TimeInterval?
        /// When they came into the conversation, and in what order.
        var joined: Int = 0
    }

    private var voices: [UInt32: Voice] = [:]
    private var joins = 0
    private var shown: RoomShowing?
    private var lastInputs: Inputs?
    private var layoutChanged: TimeInterval = 0
    private var personChanged: TimeInterval = 0
    private var largeChanged: TimeInterval = 0
    /// Who Active speaker and five-or-more show large.
    private var large: UInt32?
    /// Who an own layout has as the next to talk.
    private var next: UInt32?
    private var nextChanged: TimeInterval = 0
    private var gone: (sentence: String, at: TimeInterval)?

    mutating func step(_ inputs: Inputs, now: TimeInterval) -> Result {
        let all = [Self.me] + inputs.others
        hear(inputs, all: all, now: now)
        var mode = inputs.mode
        var backToAuto = false
        if let why = missing(for: inputs) {
            gone = (why, now)
            mode = .auto
            backToAuto = true
        } else if inputs.mode != .auto {
            gone = nil
        }
        let waits = inputs.mode.needsScreen(in: inputs.own) && !inputs.screen && !inputs.editing && !inputs.keepsPlaces
        if waits { mode = .auto }
        var asked = inputs
        asked.mode = mode
        var wanted = desired(asked, all: all, now: now)
        if asked.showsWhoIsHere { wanted = withWhoIsHere(wanted, all, asked.cameraOff) }
        if asked.alwaysIncludeMe, mode != .justMe, wanted.kind != .own, !wanted.shown.contains(Self.me) { wanted = adding(Self.me, to: wanted) }
        let picture = steady(wanted, asked, now: now)
        var sentence = why(picture, asked, now: now)
        if waits { sentence = Self.waitsForScreen }
        else if let gone, now - gone.at < Self.fallbackSaidFor, mode == .auto { sentence = gone.sentence }
        return Result(picture: picture, sentence: sentence, backToAuto: backToAuto,
                      talking: Set(voices.filter { $0.value.talked == now }.keys))
    }

    // MARK: Who is talking

    private mutating func hear(_ inputs: Inputs, all: [UInt32], now: TimeInterval) {
        let present = Set(all)
        voices = voices.filter { present.contains($0.key) }
        let sounding = all.filter(inputs.sounding.contains)
        for id in sounding {
            var voice = voices[id] ?? Voice(began: now, heard: now)
            if now - voice.heard > Self.pause { voice.began = now }
            voice.heard = now
            let talking = voice.talked.map { now - $0 < Self.conversationSeconds } ?? false
            // Several at once (laughter, everybody's "yes"): nobody new is counted until one goes on alone.
            if sounding.count >= 3, !talking { voice.began = now }
            if now - voice.began >= Self.wordSeconds {
                if !talking {
                    joins += 1
                    voice.joined = joins
                }
                voice.talked = now
            }
            voices[id] = voice
        }
    }

    private func isTalking(_ id: UInt32, _ now: TimeInterval) -> Bool {
        voices[id]?.talked.map { now - $0 < Self.conversationSeconds } ?? false
    }

    /// Those who talked in the last 20 seconds, first into the conversation first.
    private func conversation(_ all: [UInt32], _ now: TimeInterval) -> [UInt32] {
        inOrder(all.filter { isTalking($0, now) })
    }

    /// The last `count` to talk, leaving out `without`; newest first.
    private func lastToTalk(_ all: [UInt32], _ count: Int, without: [UInt32] = []) -> [UInt32] {
        let ever = all.enumerated().filter { !without.contains($0.element) && voices[$0.element]?.talked != nil }
        let sorted = ever.sorted { a, b in
            let (x, y) = (voices[a.element]!.talked!, voices[b.element]!.talked!)
            return x != y ? x > y : a.offset < b.offset
        }
        return Array(sorted.prefix(count).map(\.element))
    }

    /// By who came into the conversation first; those who never did keep the room's order, after them.
    private func inOrder(_ ids: [UInt32]) -> [UInt32] {
        ids.enumerated().sorted { a, b in
            let x = voices[a.element].flatMap { $0.talked == nil ? nil : $0.joined } ?? Int.max
            let y = voices[b.element].flatMap { $0.talked == nil ? nil : $0.joined } ?? Int.max
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }

    /// Who is large where one person is: whoever began talking last, changed at most every four seconds.
    private mutating func speaker(_ all: [UInt32], _ now: TimeInterval) -> UInt32? {
        let live = all.filter { voices[$0]?.talked == now }
        if let large, all.contains(large), live.contains(large) || live.isEmpty || now - largeChanged < Self.largeEvery { return large }
        let next = live.max { voices[$0]!.began < voices[$1]!.began } ?? lastToTalk(all, 1).first
        if next != large {
            large = next
            largeChanged = now
        }
        return next
    }

    // MARK: The table

    private func missing(for inputs: Inputs) -> String? {
        switch inputs.mode {
        case .person(let id):
            if id == Self.me || inputs.others.contains(id) { return nil }
            return "\(lastInputs?.names[id] ?? inputs.names[id] ?? "That person") left, so Auto is back"
        case .own(let id):
            return inputs.own?.id == id ? nil : "That layout was deleted, so Auto is back"
        default:
            return nil
        }
    }

    private mutating func desired(_ inputs: Inputs, all: [UInt32], now: TimeInterval) -> RoomShowing {
        switch inputs.mode {
        case .auto, .audience:
            return inputs.screen ? withScreen(inputs, all: all, now: now) : withoutScreen(all, inputs.cameraOff, now: now)
        case .activeSpeaker:
            guard all.count > 1, let main = speaker(all, now) ?? inputs.others.first(where: { $0 != RoomSecondTile.id }) else { return RoomShowing(kind: .full, main: [Self.me]) }
            return RoomShowing(kind: .large, main: [main], side: inOrder(lastToTalk(all, Self.sideSlots, without: [main])))
        case .screenAndSpeaker:
            let who = speaker(all, now) ?? inputs.sharer
            return RoomShowing(kind: .screen, side: who.map { [$0] } ?? [])
        case .sideBySide:
            guard all.count > 1 else { return RoomShowing(kind: .full, main: [Self.me]) }
            var two = lastToTalk(all, 2)
            // Fewer than two have talked: the room's others, then you.
            for id in inputs.others + [Self.me] where two.count < 2 && !two.contains(id) { two.append(id) }
            return RoomShowing(kind: .pair, main: inOrder(two), side: inOrder(lastToTalk(all, Self.underSlots, without: two)))
        case .everyone:
            return everyone(all, inputs.cameraOff)
        case .screenOnly:
            return RoomShowing(kind: .screen)
        case .justMe:
            return RoomShowing(kind: .full, main: [Self.me])
        case .person(let id):
            return RoomShowing(kind: .full, main: [id])
        case .own:
            if let layout = inputs.own, let made = own(layout, inputs, all: all, now: now) { return made }
            return inputs.screen ? withScreen(inputs, all: all, now: now) : withoutScreen(all, inputs.cameraOff, now: now)
        }
    }

    /// Who is in each part, nobody twice: your cameras, then whoever is talking, then the next, then everyone left.
    /// Nil when nothing in the layout is here (not in the editor, which shows each part\u{2019}s name).
    private mutating func own(_ layout: RoomOwnLayout, _ inputs: Inputs, all: [UInt32], now: TimeInterval) -> RoomShowing? {
        var out = RoomShowing(kind: .own, layout: layout, editing: inputs.editing)
        let parts = layout.parts
        func part(_ role: RoomLayoutRole) -> RoomLayoutPart? { parts.first { $0.known == role } }
        var used: Set<UInt32> = []
        func put(_ part: RoomLayoutPart, _ ids: [UInt32]) {
            out.placed[part.id] = ids
            out.main += ids
            used.formUnion(ids)
        }
        if let screen = part(.screen), inputs.screen { out.placed[screen.id] = [] }
        if let picture = part(.picture), picture.picture != nil { out.placed[picture.id] = [] }
        // A layout of chat and question alone is still that layout, not Auto.
        if parts.allSatisfy({ $0.known?.isPanel == true }) { for panel in parts { out.placed[panel.id] = [] } }
        if let mine = part(.me) { put(mine, [Self.me]) }
        if let second = part(.second), all.contains(RoomSecondTile.id) { put(second, [RoomSecondTile.id]) }
        // You last: with nobody talking yet, a talking part holds somebody else.
        func free() -> [UInt32] { (inputs.others + [Self.me]).filter { !used.contains($0) && $0 != RoomSecondTile.id } }
        if let talking = part(.talking) {
            let pool = free()
            let live = speaker(pool, now)
            if let who = live.flatMap({ pool.contains($0) ? $0 : nil }) ?? pool.first { put(talking, [who]) }
        }
        if let after = part(.next), let who = nextToTalk(free(), now) { put(after, [who]) }
        if let everyone = part(.everyone) {
            let left = all.filter { !used.contains($0) }
            if !left.isEmpty {
                let grid = gallery(left, inputs.cameraOff, first: lastToTalk(left, Self.everyoneSlots))
                put(everyone, grid.main)
                out.more = grid.more
            }
        }
        return out.placed.isEmpty && !inputs.editing && !inputs.keepsPlaces ? nil : out
    }

    /// The last of `pool` to talk, held as long as whoever is large is.
    private mutating func nextToTalk(_ pool: [UInt32], _ now: TimeInterval) -> UInt32? {
        if let next, pool.contains(next), now - nextChanged < Self.largeEvery { return next }
        let wanted = lastToTalk(pool, 1).first ?? next.flatMap { pool.contains($0) ? $0 : nil } ?? pool.first
        if wanted != next {
            next = wanted
            nextChanged = now
        }
        return wanted
    }

    /// Everybody. With more than there are places: you, whoever is talking (`keeping`), the last to talk, and then
    /// the others.
    private func everyone(_ all: [UInt32], _ cameraOff: Set<UInt32>, keeping: [UInt32] = []) -> RoomShowing {
        gallery(all, cameraOff, first: [Self.me] + keeping + lastToTalk(all, Self.everyoneSlots))
    }

    /// A grid of `all`, cameras before names, each in the room's order; `first` are sure of a place.
    private func gallery(_ all: [UInt32], _ cameraOff: Set<UInt32>, first: [UInt32]) -> RoomShowing {
        let ordered = all.filter { !cameraOff.contains($0) } + all.filter(cameraOff.contains)
        var chosen: Set<UInt32> = []
        for id in first + ordered where chosen.count < Self.everyoneSlots && all.contains(id) { chosen.insert(id) }
        return RoomShowing(kind: .grid, main: ordered.filter(chosen.contains), more: max(0, all.count - Self.everyoneSlots))
    }

    private mutating func withoutScreen(_ all: [UInt32], _ cameraOff: Set<UInt32>, now: TimeInterval) -> RoomShowing {
        if all.count == 1 { return RoomShowing(kind: .full, main: all) }
        if all.count == 2 { return RoomShowing(kind: .grid, main: all) }
        let talking = conversation(all, now)
        switch talking.count {
        case 0:
            return everyone(all, cameraOff)
        case 1:
            return RoomShowing(kind: .large, main: talking, side: inOrder(lastToTalk(all, Self.sideSlots, without: talking)))
        case 2:
            return RoomShowing(kind: .pair, main: talking, side: inOrder(lastToTalk(all, Self.underSlots, without: talking)))
        case 3, 4:
            return RoomShowing(kind: .grid, main: talking)
        default:
            let main = speaker(all, now) ?? talking[0]
            return RoomShowing(kind: .large, main: [main], side: inOrder(lastToTalk(all, Self.sideSlots, without: [main])))
        }
    }

    private func withScreen(_ inputs: Inputs, all: [UInt32], now: TimeInterval) -> RoomShowing {
        let sharer = inputs.sharer.flatMap { all.contains($0) ? $0 : nil }
        let others = conversation(all, now).filter { $0 != sharer }
        var side: [UInt32]
        switch others.count {
        case 0:
            side = sharer.map { [$0] } ?? []
        case 1:
            side = others
            if let sharer, isTalking(sharer, now) { side.append(sharer) }
        case 2:
            side = others
        default:
            side = lastToTalk(all, Self.sideSlots)
        }
        return RoomShowing(kind: .screen, side: inOrder(side))
    }

    /// Fills the small places with those who are here and not in the picture. With more people than places those who
    /// talked keep theirs, and you keep one.
    private func withWhoIsHere(_ picture: RoomShowing, _ all: [UInt32], _ cameraOff: Set<UInt32>) -> RoomShowing {
        var out = picture
        // A few are talking, side by side, and there is room for everybody: everybody.
        if out.kind == .grid { return everyone(all, cameraOff, keeping: out.main) }
        let places = out.kind == .screen || out.kind == .large ? Self.sideSlots : out.kind == .pair ? Self.underSlots : 0
        guard places > 0 else { return out }
        let mineIsLarge = out.main.contains(Self.me)
        if !mineIsLarge, !out.side.contains(Self.me) {
            if out.side.count >= places, let at = quietest(Array(out.side.indices), of: out.side) { out.side.remove(at: at) }
            out.side.append(Self.me)
        }
        // Your second camera last: people come first.
        let left = all.filter { !out.shown.contains($0) }
        let free = max(0, places - out.side.count)
        out.side += (left.filter { $0 != RoomSecondTile.id } + left.filter { $0 == RoomSecondTile.id }).prefix(free)
        // Those with no place are counted, on the last small tile.
        out.more = max(0, left.count - free)
        return out
    }

    private func adding(_ id: UInt32, to picture: RoomShowing) -> RoomShowing {
        var out = picture
        if out.kind == .full { out.kind = .large }
        out.side.append(id)
        if out.more > 0, id == Self.me { out.more -= 1 }
        return out
    }

    // MARK: Steadiness

    private mutating func steady(_ wanted: RoomShowing, _ inputs: Inputs, now: TimeInterval) -> RoomShowing {
        defer { lastInputs = inputs }
        guard var picture = shown, let last = lastInputs else { return take(wanted, now) }
        // A screen starting or stopping, someone coming or leaving, or a pick by hand: at once.
        if last.screen != inputs.screen || last.sharer != inputs.sharer || last.laptop != inputs.laptop || last.others != inputs.others
            || last.mode != inputs.mode || last.alwaysIncludeMe != inputs.alwaysIncludeMe || last.own != inputs.own {
            return take(wanted, now)
        }
        if wanted == picture { return picture }
        // An own layout\u{2019}s people are already held steady where they are chosen.
        if wanted.kind == .own || picture.kind == .own { return take(wanted, now) }
        if inputs.sounding.count >= 3 { return picture }
        if wanted.kind != picture.kind || wanted.main.count != picture.main.count {
            return now - layoutChanged < Self.layoutEvery ? picture : take(wanted, now)
        }
        if picture.kind == .large, wanted.main != picture.main {
            guard now - largeChanged >= Self.largeEvery || large == wanted.main.first else { return picture }
            let old = picture.main[0], new = wanted.main[0]
            picture.main = wanted.main
            if let at = picture.side.firstIndex(of: new) { picture.side[at] = old }
            largeChanged = now
            personChanged = now
            shown = picture
            return picture
        }
        guard now - personChanged >= Self.personEvery else { return picture }
        if let new = wanted.main.first(where: { !picture.main.contains($0) }),
           let at = quietest(picture.main.indices.filter { !wanted.main.contains(picture.main[$0]) }, of: picture.main) {
            let old = picture.main[at]
            picture.main[at] = new
            if let side = picture.side.firstIndex(of: new) {
                if wanted.side.contains(old) { picture.side[side] = old } else { picture.side.remove(at: side) }
            }
        } else {
            let new = wanted.side.first { !picture.side.contains($0) }
            let at = quietest(picture.side.indices.filter { !wanted.side.contains(picture.side[$0]) }, of: picture.side)
            switch (new, at) {
            case (let new?, let at?): picture.side[at] = new
            case (let new?, nil): picture.side.append(new)
            case (nil, let at?): picture.side.remove(at: at)
            case (nil, nil): return picture   // the same people: nobody swaps places
            }
        }
        picture.more = wanted.more
        personChanged = now
        shown = picture
        return picture
    }

    private func quietest(_ places: [Int], of ids: [UInt32]) -> Int? {
        places.min { (voices[ids[$0]]?.talked ?? -.infinity) < (voices[ids[$1]]?.talked ?? -.infinity) }
    }

    private mutating func take(_ picture: RoomShowing, _ now: TimeInterval) -> RoomShowing {
        shown = picture
        layoutChanged = now
        personChanged = now
        if picture.kind == .large, large != picture.main.first {
            large = picture.main.first
            largeChanged = now
        }
        return picture
    }

    // MARK: The sentence

    private func why(_ picture: RoomShowing, _ inputs: Inputs, now: TimeInterval) -> String {
        func name(_ id: UInt32) -> String { id == Self.me ? "you" : inputs.names[id] ?? "Guest" }
        func capital(_ words: String) -> String { words.prefix(1).uppercased() + words.dropFirst() }
        func talk(_ ids: [UInt32]) -> String {
            let names = ids.map(name)
            switch names.count {
            case 1: return capital(names[0]) + (ids[0] == Self.me ? " are talking" : " is talking")
            case 2: return capital("\(names[0]) and \(names[1]) are talking")
            case 3: return capital("\(names[0]), \(names[1]) and \(names[2]) are talking")
            default: return "\(names.count) people are talking"
            }
        }
        var screenName: String
        switch inputs.sharer {
        case Self.me?: screenName = "your screen"
        case let id?: screenName = "\(name(id))\u{2019}s screen"
        case nil: screenName = "the screen"
        }
        if let laptop = inputs.laptop { screenName = "\(laptop)\u{2019}s screen" }
        switch inputs.mode {
        case .auto, .audience:
            break
        case .activeSpeaker: return "Active speaker, large"
        case .screenAndSpeaker: return "The screen and the active speaker"
        case .sideBySide: return "Active and second speaker, side by side"
        case .everyone: return "Gallery"
        case .screenOnly: return "Only the screen"
        case .justMe: return "Only you"
        case .person(let id): return id == Self.me ? "Only you" : "Only \(name(id))"
        case .own:
            if picture.kind == .own { return "Your layout \u{201C}\(inputs.own?.name ?? "")\u{201D}" }
            return "Nothing in this layout is here now, so people are shown"
        }
        let all = [Self.me] + inputs.others
        let talking = conversation(all, now)
        if picture.kind == .screen {
            let others = talking.filter { $0 != inputs.sharer }
            if others.isEmpty { return "Showing \(screenName)" }
            return "\(talk(others)) over \(screenName)"
        }
        if all.count == 1 { return "Only you are here" }
        if all.count == 2 { return "Two of you, side by side" }
        if talking.isEmpty { return "Nobody is talking, so everyone is shown" }
        if talking.count >= 5, let first = picture.main.first { return talk([first]) }
        return talk(talking)
    }
}
