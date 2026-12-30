//
//  RoomSpokenPicture.swift
//  Greenroom Rooms
//
//  "Describe it", live: what is on each picture and where, read from the way people talk. Every sentence is read in
//  order from the start each time, so a later one corrects an earlier one. A picture named is carried on to the
//  sentences after it; a fragment belongs to the part spoken of last; "all I said is for the audience screen" moves it
//  there. It takes over the pictures once somebody says where or how big. Pure.
//

import Foundation

struct RoomSpokenPicture: Equatable {
    enum Side: Equatable { case left, right, top, bottom, middle }
    enum Size: Equatable { case small, big, half }

    struct Item: Equatable {
        var role: RoomLayoutRole
        var across: Side? = nil
        /// Top or bottom, beside `across`: both make a corner.
        var up: Side? = nil
        var size: Size? = nil
        var fill = false
        var shape: LayerShape? = nil
    }

    /// Where the pictures\u{2019} parts are, once the words say where. Empty: the word lists\u{2019} reading stands.
    var items: [RoomLiveScreen: [Item]] = [:]
    /// The picture being spoken about, and every one named.
    var surface: RoomLiveScreen? = nil
    var named: Set<RoomLiveScreen> = []
    var last: RoomLayoutRole? = nil
    /// Moves and sizes made after, done again over a new reading.
    var hand: [RoomSpokenCommand] = []

    var engaged: Bool { !items.isEmpty }

    // MARK: What was misheard, and what is only noise

    /// Fillers and restarts go, and the few words the Mac is known to mishear where they can mean only one thing.
    static func repaired(_ sentence: String) -> String {
        var text = " " + sentence.lowercased().replacingOccurrences(of: "\u{2019}", with: "").replacingOccurrences(of: "'", with: "") + " "
        for (pattern, with) in repairs {
            text = text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        return RoomSpokenDisplays.pointed(text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.")))
    }

    private static let repairs: [(String, String)] = [
        ("\\.\\.\\.|\u{2026}", " , "),
        ("\\b(um+|uh+|uhm+|erm|er|hmm+|mm+|you know|kind of|sort of|basically)\\b,?", " "),
        ("^ *(right|okay|ok),(?= )", " "),
        ("^ *(okay|ok|alright|right so|so|and|also|then|yeah|well)\\b,? *((okay|so|and|yeah)\\b,? *)*", " "),
        ("\\bno,? +(wait|sorry|actually|i mean)\\b,?|\\boh,? no\\b|\\bno,(?= )", " "),
        ("\\bscreen +(chair|sheer|shear|shed|chart|chef)\\b", "screen share"),
        ("\\baudience +(group|grip|scream|green)\\b", "audience screen"),
        ("\\bcut[ -]?(out|off)(?= +of +(me|my))|(?<=\\b(my|a|the) )cut[ -](out|off)\\b|(?<=\\bmy )cutoff\\b", "cutout"),
        ("\\bright +(hand +)?bottom\\b", "bottom right"), ("\\bleft +(hand +)?bottom\\b", "bottom left"),
        ("\\bright +(hand +)?top\\b", "top right"), ("\\bleft +(hand +)?top\\b", "top left"),
        ("\\blower(?= +(right|left))", "bottom"), ("\\bupper(?= +(right|left))", "top"),
    ]

    // MARK: Words

    private enum Word: Equatable {
        case surface(RoomLiveScreen), part(RoomLayoutRole), side(Side), size(Size), shape(LayerShape)
        case fill, full, corner, sameCorner, no, same, that, swapped, soft, retro, other
    }

    private static let phrases: [(words: [String], word: Word)] = {
        var out: [(String, Word)] = []
        func all(_ word: Word, _ list: String) { out += list.split(separator: "|").map { (String($0), word) } }
        for (phrase, screen) in RoomNudgeWords.screenNames where screen.pictured { out.append((phrase, .surface(screen))) }
        all(.surface(.recording), "recording layout|recorded video|recorded|recordings|the video")
        all(.surface(.recording), "saved video|for the video|video file|the file")
        all(.surface(.audience), RoomHearing.audiencePlaces + "|the room gets|for the people in the room|the people in the room")
        for (phrase, role) in RoomNudgeWords.names where !["you", "video", "cutout"].contains(phrase) { out.append((phrase, .part(role))) }
        all(.part(.screen), "screen share|screenshare|shared screen|my screen|slides|my slides|keynote|deck|presentation|what i share|what im sharing")
        all(.part(.me), "cutout|cutout of my own face|cutout of my face|cutout of me|cutout of myself|my own face|face cam|facecam|webcam|my webcam|bubble of me|circle of me|picture of me|video of me")
        all(.part(.list), "list of participants|participants list|participant list|list of people|people list|list of names|names|who is here|whos here")
        all(.part(.everyone), "everyones faces|everyones video|gallery|grid")
        all(.shape(.circle), "circle|circular|round|bubble")
        all(.fill, "rest of the screen|rest of the space|rest of the picture|rest of the area|rest of it|the rest|everything else|remaining space|remaining area|remainder|whatever is left|whats left|what is left|all the other space|the other space|leftover space")
        all(.full, "full screen|fullscreen|whole screen|entire screen|whole picture|whole thing|fills the screen|fill the screen")
        all(.side(.right), "right hand side|right side|on the right|to the right|at the right|the right|right")
        all(.side(.left), "left hand side|left side|on the left|to the left|at the left|the left|left")
        all(.side(.top), "up top|at the top|on top|top")
        all(.side(.bottom), "at the bottom|on the bottom|along the bottom|bottom|underneath|below")
        all(.side(.middle), "in the middle|in the centre|in the center|middle|centre|center")
        all(.size(.small), "little small|a bit small|quite small|fairly small|really small|very small|small|tiny|narrow|thin|slim|skinny|little")
        all(.size(.big), "really big|very big|quite big|big|large|wide|huge")
        all(.size(.half), "half of the screen|half the screen|half")
        all(.corner, "corner")
        all(.no, "without|dont show|do not show|dont want|no|not|remove|hide|get rid of|take away|drop|leave out")
        all(.sameCorner, "same corner|in the same corner")
        all(.same, "same as|the same as|same thing as|the same thing|do the same|same thing|the same|like that|that plus|that but|that without|that minus|copy of|mirrors")
        all(.that, "sees that|see that|put that|put it|show that|show them that")
        all(.swapped, "swap them over|swap them round|swap them around|swap them|the other way round|the other way around|other way round|flipped|swapped over")
        all(.soft, "and|with|plus|then|but")
        all(.retro, "all of what i just said|all of what i said|everything i just said|everything i said|what i just said|all of that|all that|all of this|that was all|that was|that is all|thats all|this is all|this is|that is|thats|those are")
        // These hold a word above and mean nothing by it.
        all(.other, "right now|all right|thats right|in front of me|in front of|on the screen|of the screen|on screen|for me|a little bit|a little|little bit")
        return out.map { ($0.0.split(separator: " ").map(String.init), $0.1) }.sorted { $0.0.count > $1.0.count }
    }()

    private static func words(_ text: String) -> [[Word]] {
        text.split { ".!?;\n".contains($0) }.map { sentence in
            let raw = sentence.replacingOccurrences(of: ",", with: " and ")
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
            var out: [Word] = [], at = 0
            while at < raw.count {
                if let found = phrases.first(where: { at + $0.words.count <= raw.count && Array(raw[at..<at + $0.words.count]) == $0.words }) {
                    // "My cutout", "a bubble of me": the shape and who it is, in one.
                    if found.word == .part(.me) && found.words.contains("cutout") { out.append(.shape(.cutout)) }
                    if found.word == .part(.me) && found.words.contains(where: { $0 == "bubble" || $0 == "circle" }) {
                        out.append(.shape(.circle))
                    }
                    out.append(found.word)
                    at += found.words.count
                } else {
                    out.append(.other)
                    at += 1
                }
            }
            return out
        }
    }

    private static func has(_ text: String, _ pattern: String) -> Bool {
        (" " + text + " ").range(of: "\\b(\(pattern))\\b", options: .regularExpression) != nil
    }

    /// It asks for a change to what is there ("a bit bigger", "move me"), which is not a description.
    static func isMove(_ text: String) -> Bool {
        has(text, "move|shift|nudge|push|slide|scoot|bigger|smaller|larger|wider|narrower|higher|lower|more|less|again|swap|switch|flip|undo|mirror|too (big|small|much|far)|grow|shrink|back a bit|in front|to the front")
            || has(text, "(a bit|a little|slightly|a touch|a lot)( more)? (to the )?(left|right|up|down)")
    }

    /// Where or how big: from here on the pictures are read as described.
    static func describes(_ text: String) -> Bool {
        let all = words(text).joined()
        // "Do the same for the video but swap them over" describes that picture, move words and all.
        if (all.contains(.same) && all.contains(.swapped) || all.contains(.that))
            && all.contains(where: { if case .surface = $0 { return true }; return false }) {
            return true
        }
        guard !isMove(text) else { return false }
        return all.contains { word in
            switch word {
            case .side, .fill, .full, .corner: return true
            case .size: return all.contains { if case .part = $0 { return true }; return false } || all.count <= 3
            default: return false
            }
        }
    }

    /// It speaks of a part or a place: saying nothing back would leave it unheard.
    static func speaks(_ text: String) -> Bool {
        words(text).joined().contains { word in
            switch word {
            case .part, .side, .size, .fill, .full, .corner: return true
            default: return false
            }
        }
    }

    // MARK: Reading

    /// A picture only mentioned: what comes next is about it.
    mutating func note(_ text: String) {
        for word in Self.words(text).joined() {
            if case .surface(let screen) = word {
                surface = screen
                named.insert(screen)
            }
            if case .part(let role) = word { last = role }
        }
    }

    /// Reads one sentence into the pictures. `settled` is false while it is still being heard: a fragment waits.
    mutating func read(_ text: String, settled: Bool, fallback: RoomLiveScreen) {
        for sentence in Self.words(text) { read(sentence, settled: settled, fallback: fallback) }
    }

    private struct Pending {
        var across: Side? = nil, up: Side? = nil, size: Size? = nil, fill = false, shape: LayerShape? = nil
        var empty: Bool { across == nil && up == nil && size == nil && !fill && shape == nil }
    }

    private mutating func read(_ sentence: [Word], settled: Bool, fallback: RoomLiveScreen) {
        let surfaces = sentence.compactMap { if case .surface(let s) = $0 { return s }; return nil as RoomLiveScreen? }
        // "All that is for the audience screen": what was put elsewhere without that screen being named goes there.
        if sentence.contains(.retro), let to = surfaces.last,
           !sentence.contains(where: { if case .part = $0 { return true }; return false }) {
            for from in Array(items.keys) where from != to && !named.contains(from) {
                for item in items[from] ?? [] where !(items[to] ?? []).contains(where: { $0.role == item.role }) {
                    items[to, default: []].append(item)
                }
                items[from] = []
            }
            surface = to
            named.insert(to)
            return
        }
        named.formUnion(surfaces)
        let earlier = surface
        var screen = surfaces.first ?? surface ?? fallback
        var current: RoomLayoutRole? = nil, pending = Pending(), no = false, copying = false
        var copied = false
        /// "The same": what the other picture has, to start this one from.
        func copy(to target: RoomLiveScreen) {
            let other = surfaces.first { $0 != target } ?? (earlier != target ? earlier : nil)
                ?? items.keys.first { $0 != target && items[$0]?.isEmpty == false }
            guard let other, let list = items[other], !list.isEmpty else { return }
            items[target] = list
            copied = true
        }

        func change(_ role: RoomLayoutRole, _ body: (inout Item) -> Void) {
            var list = items[screen] ?? []
            if !list.contains(where: { $0.role == role }) { list.append(Item(role: role)) }
            guard let at = list.firstIndex(where: { $0.role == role }) else { return }
            body(&list[at])
            // One part fills what is left, and one lies in each place.
            if list[at].fill { for i in list.indices where i != at { list[i].fill = false } }
            items[screen] = list
        }
        func give(_ role: RoomLayoutRole) {
            let now = pending
            pending = Pending()
            change(role) { item in
                // "Top" and "right" make a corner, in either order and said apart.
                if let side = now.across { item.across = side; item.fill = false }
                if let side = now.up { item.up = side; item.fill = false }
                if let size = now.size { item.size = size }
                if now.fill { item.fill = true; item.across = nil; item.up = nil; item.size = nil }
                if let shape = now.shape { item.shape = shape }
            }
        }
        /// Said of the part just named, unless it already has one: then it waits for the next.
        func say(_ body: (inout Pending) -> Void) {
            body(&pending)
            if let role = current { give(role) }
        }

        for word in sentence {
            switch word {
            case .surface(let to):
                screen = to
                surface = to
                if copying && !copied { copy(to: to) }
                no = false
            case .part(let role):
                if no {
                    items[screen]?.removeAll { $0.role == role }
                    if items[screen] == nil { items[screen] = [] }
                    no = false
                    current = nil
                    continue
                }
                current = role
                last = role
                give(role)
            case .side(let side):
                if no { no = false; continue }
                say { p in
                    if side == .top || side == .bottom { p.up = side }
                    else if side == .middle { p.across = .middle; p.up = .middle }
                    else { p.across = side }
                }
            case .corner:
                // "The top right corner" already said which.
                let placed = items[screen]?.first { $0.role == current }
                say { p in
                    if p.across == nil && placed?.across == nil { p.across = .right }
                    if p.up == nil && placed?.up == nil { p.up = .bottom }
                }
            case .size(let size):
                if no { no = false; continue }
                say { $0.size = size }
            case .sameCorner:
                let corner = items.values.joined().first { $0.across != nil && $0.up != nil && $0.role != current }
                say { $0.across = corner?.across ?? .right; $0.up = corner?.up ?? .bottom }
            case .shape(let shape):
                if no { continue }
                pending.shape = shape
                if let role = current, role.shapes.contains(shape) { give(role) }
                else if shape == .cutout && current == nil { pending.shape = .cutout }
            case .fill, .full:
                // Before the part it is said of, or after it: "the rest is my slides", "my slides take the rest".
                if let role = current, pending.empty { change(role) { $0.fill = true; $0.across = nil; $0.up = nil; $0.size = nil } }
                else { pending.fill = true }
                current = nil
            case .no: no = true
            case .same:
                copying = true
                // Said after the picture it is for; else it waits for that picture to be named.
                if surfaces.first == screen || surfaces.isEmpty { copy(to: screen) }
            case .that:
                if let role = last { current = role; give(role) }
            case .swapped:
                for i in (items[screen] ?? []).indices {
                    let side = items[screen]![i].across
                    items[screen]![i].across = side == .left ? .right : side == .right ? .left : side
                }
            case .soft:
                // ", big," with no part in it is said of the part before.
                if current == nil && pending.size != nil && pending.across == nil && pending.up == nil && !pending.fill,
                   let role = last { give(role) }
                current = nil
                no = false
            case .retro, .other: break
            }
        }
        // What was said of no part belongs to the one spoken of last. While still being heard, it waits.
        if !pending.empty, settled, let role = current ?? last, items[screen]?.contains(where: { $0.role == role }) == true {
            give(role)
        }
        surface = surfaces.last ?? surface ?? screen
    }

    // MARK: Taking over

    /// What is on the pictures now, as items: what was there before the words said where.
    mutating func seed(_ screens: [RoomLiveScreen: [RoomLayoutPart]]) {
        for (screen, parts) in screens where screen.pictured && items[screen] == nil && !parts.isEmpty {
            items[screen] = parts.compactMap { part in
                guard let role = part.known else { return nil }
                var item = Item(role: role)
                let r = part.rect
                if parts.count > 1 && r.w < 0.4 && r.h < 0.4 {
                    item.across = r.x + r.w / 2 > 0.5 ? .right : .left
                    item.up = r.y + r.h / 2 > 0.5 ? .bottom : .top
                } else if parts.count > 1 && r.w < 0.4 {
                    item.across = r.x + r.w / 2 > 0.5 ? .right : .left
                }
                if part.drawnShape == .cutout || part.drawnShape == .circle { item.shape = part.drawnShape }
                return item
            }
        }
    }

    // MARK: The layout

    private static let cameras: Set<RoomLayoutRole> = [.me, .second]
    private static let words: Set<RoomLayoutRole> = [.chat, .question, .code, .list]

    /// Every part given a side would leave the middle of the picture empty: the main one takes what the others leave,
    /// which puts it on its side of them.
    private static func fillTheMiddle(_ rest: inout [Item]) {
        func sided(_ item: Item) -> Bool {
            !item.fill && (item.across == .left || item.across == .right || item.up == .top || item.up == .bottom)
        }
        guard !rest.isEmpty, rest.allSatisfy(sided) else { return }
        func rank(_ item: Item) -> Int {
            let kind = item.role == .screen ? 0 : cameras.contains(item.role) ? 2 : words.contains(item.role) ? 3 : 1
            let size = item.size == .big || item.size == .half ? 0 : item.size == nil ? 1 : 2
            return kind * 10 + size
        }
        let main = rest.indices.min { rank(rest[$0]) < rank(rest[$1]) }!
        rest[main].across = nil
        rest[main].up = nil
        rest[main].size = nil
    }

    /// Left and right changed over: the sides kept are the ones the mirrored picture has, so that a later word or step
    /// draws it the same way and not turned back.
    mutating func mirrored(_ screen: RoomLiveScreen, to parts: [RoomLayoutPart]) {
        for i in (items[screen] ?? []).indices {
            guard let part = parts.first(where: { $0.known == items[screen]![i].role }) else { continue }
            let r = part.rect
            if items[screen]![i].across != .middle { items[screen]![i].across = r.w < 0.6 ? (r.x + r.w / 2 > 0.5 ? .right : .left) : nil }
        }
        hand.removeAll { command in
            guard command.spot?.screen == screen else { return false }
            switch command {
            case .move, .place, .swap: return true
            default: return false
            }
        }
    }

    /// Columns at the sides, strips above and below, what is left for the main thing, and cameras over that.
    static func layout(_ items: [Item]) -> [RoomLayoutPart] {
        let mx = RoomLayoutWish.marginX, my = RoomLayoutWish.marginY
        let pictured = items.contains { !cameras.contains($0.role) }
        func cornered(_ item: Item) -> Bool { item.across != nil && item.up != nil && item.up != .middle && !item.fill }
        // Over the rest: a camera beside a picture, and anything put in a corner while something else is the main thing.
        let based = items.contains { !cornered($0) }
        var floats = items.filter { item in
            !item.fill && (pictured && cameras.contains(item.role) && item.size != .big && item.size != .half
                || based && cornered(item))
        }
        var rest = items.filter { item in !floats.contains { $0.role == item.role } }
        // Words with no place go beside a picture that has none either.
        if rest.contains(where: { !words.contains($0.role) }) {
            for i in rest.indices where words.contains(rest[i].role) && rest[i].across == nil && rest[i].up == nil && !rest[i].fill {
                rest[i].across = .right
            }
        }
        // All of them over the rest and no rest: the camera is the picture behind.
        if rest.isEmpty, let n = floats.firstIndex(where: { cameras.contains($0.role) }) ?? floats.indices.first {
            var main = floats.remove(at: n)
            (main.across, main.up, main.size) = (nil, nil, nil)
            rest = [main]
        }
        fillTheMiddle(&rest)
        var area = UnitRect(x: mx, y: my, w: 1 - 2 * mx, h: 1 - 2 * my)
        var out: [RoomLayoutPart] = []
        func part(_ item: Item, _ rect: UnitRect) -> RoomLayoutPart {
            var made = RoomLayoutPart(id: item.role.rawValue, role: item.role, rect: rect)
            if let shape = item.shape, item.role.shapes.contains(shape) { made.shape = shape.rawValue }
            return made
        }
        func stack(_ list: [Item], in box: UnitRect) {
            guard !list.isEmpty else { return }
            let each = (box.h - my * Double(list.count - 1)) / Double(list.count)
            for (n, item) in list.enumerated() {
                out.append(part(item, UnitRect(x: box.x, y: box.y + Double(n) * (each + my), w: box.w, h: each)))
            }
        }
        for side in [Side.left, .right] {
            let list = rest.filter { $0.across == side && !$0.fill }
            guard !list.isEmpty else { continue }
            let w = list.contains { $0.size == .half } ? (1 - 3 * mx) / 2 : list.contains { $0.size == .big } ? 0.38
                : list.contains { $0.size == .small } ? 0.21 : 0.28
            stack(list, in: UnitRect(x: side == .left ? area.x : area.maxX - w, y: area.y, w: w, h: area.h))
            if side == .left { area.x += w + mx }
            area.w -= w + mx
            rest.removeAll { item in list.contains { $0.role == item.role } }
        }
        for side in [Side.top, .bottom] {
            let list = rest.filter { $0.up == side && !$0.fill }
            guard !list.isEmpty else { continue }
            let h = list.contains { $0.size == .half } ? (1 - 3 * my) / 2 : list.contains { $0.size == .big } ? 0.36
                : list.contains { $0.size == .small } ? 0.18 : 0.25
            let each = (area.w - mx * Double(list.count - 1)) / Double(list.count)
            for (n, item) in list.enumerated() {
                out.append(part(item, UnitRect(x: area.x + Double(n) * (each + mx), y: side == .top ? area.y : area.maxY - h,
                                               w: each, h: h)))
            }
            if side == .top { area.y += h + my }
            area.h -= h + my
            rest.removeAll { item in list.contains { $0.role == item.role } }
        }
        if !rest.isEmpty {
            let each = (area.w - mx * Double(rest.count - 1)) / Double(rest.count)
            for (n, item) in rest.enumerated() {
                out.append(part(item, UnitRect(x: area.x + Double(n) * (each + mx), y: area.y, w: each, h: area.h)))
            }
        }
        // Over what is left, so never over a column of words.
        for (n, item) in floats.enumerated() {
            let side = item.size == .small ? 0.2 : item.size == .big || item.size == .half ? 0.36 : 0.26
            var w = side, h = side
            if item.shape == .circle { w = side * 9 / 16 }
            if item.shape == .cutout { h = side * 1.5 }
            let across = item.across ?? (n == 0 ? .right : .left), up = item.up ?? .bottom
            let x = across == .left ? area.x + mx : across == .middle ? area.x + (area.w - w) / 2 : area.maxX - mx - w
            // A cutout stands on the picture\u{2019}s foot.
            let gap = item.shape == .cutout ? 0 : my
            let y = up == .top ? area.y + my : up == .middle ? area.y + (area.h - h) / 2 : area.maxY - gap - h
            out.append(part(item, UnitRect(x: x, y: y, w: w, h: h)))
        }
        return out
    }
}
