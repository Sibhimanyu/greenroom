//
//  RoomNudgeWords.swift
//  Greenroom Rooms
//
//  "Describe it", live: a spoken piece that moves, sizes or swaps something already there, or takes a change back,
//  turned into `RoomSpokenCommand`s with what was talked about last. Never a guess between two things: it asks. Also the
//  words that name a thing on the page, for showing which one is meant while it is still being said. Pure.
//

import Foundation

/// What the words can point at.
struct RoomNudgeContext: Equatable {
    /// The screens there are, and each one\u{2019}s parts as they are drawn now.
    var screens: [RoomLiveScreen: [RoomLayoutPart]] = [:]
    /// The screens talked about last: more than one when one sentence changed several.
    var lastScreens: [RoomLiveScreen] = []
    var lastRole: RoomLayoutRole? = nil
    /// Under the pointer, else pressed last.
    var pointed: RoomLiveSpot? = nil
    var lastNudge: [RoomSpokenCommand] = []
    /// What a display is called.
    var titles: [RoomLiveScreen: String] = [:]

    func title(_ screen: RoomLiveScreen) -> String { titles[screen] ?? screen.title }
}

struct RoomNudgeQuestion: Equatable {
    struct Option: Equatable {
        var title: String
        var commands: [RoomSpokenCommand]
    }
    var words: String
    var options: [Option]
}

enum RoomNudgeRead: Equatable {
    case commands([RoomSpokenCommand])
    case ask(RoomNudgeQuestion)
    /// Understood, and nothing is to change ("perfect").
    case nothing
}

enum RoomNudgeWords {
    // MARK: The words

    static func words(_ piece: String) -> [String] {
        piece.lowercased().replacingOccurrences(of: "\u{2019}", with: "").replacingOccurrences(of: "'", with: "")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func has(_ text: String, _ phrases: [String]) -> Bool { phrases.contains { text.contains(" \($0) ") } }

    /// Said alone (after "no", "ok" and the like are dropped), these take the last change back.
    static func isUndo(_ piece: String) -> Bool {
        var said = words(piece)
        while let first = said.first, ["no", "oh", "um", "uh", "actually", "please", "ok", "okay", "and", "so", "wait"].contains(first), said.count > 1 {
            said.removeFirst()
        }
        if said.last == "please" { said.removeLast() }
        let text = said.joined(separator: " ")
        // "Like before", "back to the right, like it was", "go back to how it was before that".
        let before = "^((go|put it|make it|change it|set it) )?(back )?(to (the )?((right|left) )?)?(to )?"
            + "(like|as|how|the way) (it )?(was( (before( that)?|earlier))?|before( that)?|earlier)$"
        return ["undo", "undo that", "undo it", "take that away", "take that back", "take it back", "scratch that",
                "put it back", "go back", "revert", "revert that"].contains(text)
            || text.range(of: before, options: .regularExpression) != nil
    }

    /// A part\u{2019}s names, longest first.
    static let names: [(String, RoomLayoutRole)] = [
        ("second camera", .second), ("other camera", .second), ("desk camera", .second),
        ("screen share", .screen), ("shared screen", .screen), ("my screen", .screen), ("screenshare", .screen),
        ("slides", .screen), ("the screen", .screen), ("screen", .screen), ("presentation", .screen),
        ("messages", .chat), ("chat", .chat),
        ("my face", .me), ("my camera view", .me), ("my camera", .me), ("my video", .me), ("cutout", .me), ("camera", .me),
        ("myself", .me), ("me", .me), ("you", .me), ("face", .me), ("video", .me),
        ("question", .question), ("questions", .question),
        ("list of participants", .list), ("participants list", .list), ("participant list", .list), ("participants", .list),
        ("list of people", .list), ("people list", .list), ("list of names", .list), ("names", .list),
        ("who is here", .list), ("whos here", .list),
        ("everyones faces", .everyone), ("everyones video", .everyone), ("gallery", .everyone), ("grid", .everyone),
        ("everyone", .everyone), ("people", .everyone), ("students", .everyone), ("faces", .everyone),
        ("speaker", .talking), ("qr code", .code), ("code", .code), ("picture", .picture),
    ]

    /// The words for the audience screen are the ones the word lists already listen for.
    static let screenNames: [(String, RoomLiveScreen)] = ["audience screen", "audience display"].map { ($0, .audience) }
        + RoomHearing.cues(.audienceScreen).filter { $0 != "second screen" }.map { ($0, .audience) }
        + [
        ("my private screen", .display), ("my second screen", .display2), ("my third screen", .display3),
        ("my fourth screen", .display4), ("my monitor", .display),
        ("private display", .display), ("private screen", .display), ("second monitor", .display), ("second screen", .display),
        ("my display", .display), ("recording", .recording), ("presenters laptop", .laptop), ("presenter laptop", .laptop),
        ("laptop", .laptop),
    ]

    /// The first thing on the page these words name: the words as they were said, and what they mean. For the
    /// lift and the green word while it is still being said.
    static func named(_ text: String, context: RoomNudgeContext) -> [(range: Range<String.Index>, screen: RoomLiveScreen, role: RoomLayoutRole?)] {
        var out: [(Range<String.Index>, RoomLiveScreen, RoomLayoutRole?)] = []
        var taken: [Range<String.Index>] = []
        var screen = context.lastScreens.first
        func find(_ phrase: String, _ use: (Range<String.Index>) -> Void) {
            var from = text.startIndex
            while let range = text.range(of: phrase, options: .caseInsensitive, range: from..<text.endIndex) {
                from = range.upperBound
                let before = range.lowerBound == text.startIndex || !text[text.index(before: range.lowerBound)].isLetter
                let after = range.upperBound == text.endIndex || !text[range.upperBound].isLetter
                if before && after && !taken.contains(where: { $0.overlaps(range) }) { taken.append(range); use(range) }
            }
        }
        for (phrase, named) in screenNames {
            find(phrase) { range in
                guard context.screens[named] != nil else { return }
                out.append((range, named, nil))
                screen = named
            }
        }
        for (phrase, role) in names where phrase != "you" {
            find(phrase) { range in
                let holding = RoomLiveScreen.allCases.filter { context.screens[$0]?.contains { $0.known == role } == true }
                guard let on = screen.flatMap({ holding.contains($0) ? $0 : nil }) ?? holding.first else { return }
                out.append((range, on, role))
            }
        }
        return out.sorted { $0.0.lowerBound < $1.0.lowerBound }
    }

    // MARK: Reading a piece

    static func read(_ piece: String, context: RoomNudgeContext) -> RoomNudgeRead? {
        let said = words(piece)
        guard !said.isEmpty else { return nil }
        // "Count down five seconds" is a setting; nothing is being moved down.
        let t = (" " + said.joined(separator: " ") + " ").replacingOccurrences(of: " count down ", with: " countdown ")
        if isUndo(piece) { return .commands([.undo]) }

        // Following the last nudge.
        let short = said.count <= 6
        if short, has(t, ["perfect", "thats good", "thats great", "looks good", "thats perfect", "leave it there", "thats it there"]),
           !context.lastNudge.isEmpty { return .nothing }
        if short, has(t, ["too much", "too far", "back a bit", "a bit back", "not that much", "too big now", "little less"]),
           !context.lastNudge.isEmpty { return .commands(context.lastNudge.map(half)) }
        let target = parts(t)
        if short, target.isEmpty, has(t, ["more", "again", "keep going", "carry on", "further", "even more"]),
           !has(t, ["no", "not", "dont", "once more say"]), !context.lastNudge.isEmpty {
            return .commands(context.lastNudge)
        }

        let amount: Double = has(t, ["a bit", "a little", "slightly", "a touch", "a tad", "little bit", "a fraction", "bit"])
            ? RoomLiveAmount.little
            : has(t, ["a lot", "much", "way", "lots", "far", "a long way", "loads"]) ? RoomLiveAmount.lot : RoomLiveAmount.usual

        // What is being asked.
        if has(t, ["other side"]) { return otherSide(t, context, target) }
        if short, has(t, ["lose", "drop", "remove", "get rid of", "take away"]), let role = target.first {
            return screenFor(t, context, roles: [role]) { .take($0, role) }
        }
        if has(t, ["switch the sides", "switch sides", "swap the sides", "swap sides", "flip it", "flip the layout", "mirror", "flip the sides",
                   "other way round", "other way around", "switch them round", "swap them round", "swap them over"]) {
            return screenOnly(t, context) { .mirror($0) }
        }
        if has(t, ["swap", "exchange", "switch"]), !has(t, ["screens", "displays", "monitors", "off", "on"]) {
            let two = target.filter { $0 != .screen || t.contains(" screen ") || t.contains(" slides ") }
            if two.count == 2 { return screenFor(t, context, roles: two) { .swap($0, two[0], two[1]) } }
            if has(t, ["them", "these", "those", "the two"]) || two.isEmpty && has(t, ["swap", "switch"]) && said.count <= 4 {
                return screenOnly(t, context) { .mirror($0) }
            }
            if two.count == 1, let last = context.lastRole, last != two[0] {
                return screenFor(t, context, roles: [two[0], last]) { .swap($0, two[0], last) }
            }
            return nil
        }

        let bigger = has(t, ["bigger", "larger", "expand", "grow", "wider", "enlarge", "increase", "taller", "too small", "more room", "more space", "zoom up"])
        let smaller = has(t, ["smaller", "shrink", "reduce", "narrower", "decrease", "too big", "shorter", "less space", "less room"])
        let shape: LayerShape? = has(t, ["circle", "circular", "round bubble", "bubble", "a round"]) ? .circle
            : has(t, ["rounded"]) ? .rounded : has(t, ["square", "rectangle"]) ? .rectangle : nil
        let front = has(t, ["in front", "to the front", "on top of", "forward", "above the"])
        let corner: RoomLivePlace? = has(t, ["top left", "upper left"]) ? .topLeft : has(t, ["top right", "upper right"]) ? .topRight
            : has(t, ["bottom left", "lower left"]) ? .bottomLeft : has(t, ["bottom right", "lower right"]) ? .bottomRight : nil
        let way: RoomLiveDirection? = has(t, ["to the right", "rightwards", "right a", "a bit right", "little right", "more right", "right side of"]) || t.hasSuffix(" right ") && has(t, ["move", "shift", "nudge", "push", "slide", "it", "bit"]) ? .right
            : has(t, ["to the left", "leftwards", "left a", "a bit left", "little left", "more left"]) || t.hasSuffix(" left ") ? .left
            : has(t, ["up", "upwards", "higher", "upward"]) ? .up
            : has(t, ["down", "downwards", "lower", "downward"]) ? .down : nil
        let moving = has(t, ["move", "shift", "nudge", "push", "slide", "bring", "scoot", "drag", "higher", "lower"])
        var place: RoomLivePlace? = corner
        if place == nil, has(t, ["in the middle", "in the centre", "in the center", "to the middle", "to the centre", "to the center"]) { place = .middle }
        if place == nil, has(t, ["full screen", "fullscreen", "fill the", "whole picture", "the whole screen", "fill it"]) { place = .full }
        if place == nil, has(t, ["on the right", "at the right", "on the right side", "the right side", "the right hand side"]) { place = .right }
        if place == nil, has(t, ["on the left", "at the left", "on the left side", "the left side", "the left hand side"]) { place = .left }
        if place == nil, has(t, ["on top", "at the top", "up top"]), !front { place = .top }
        if place == nil, has(t, ["at the bottom", "on the bottom", "underneath"]) { place = .bottom }
        // "To the right" with a move word or an amount is a nudge; a bare "on the right" is a place.
        let nudging = way != nil && (moving || amount != RoomLiveAmount.usual || said.count <= 5 && corner == nil)

        let kind: ((RoomLiveScreen, RoomLayoutRole) -> RoomSpokenCommand)?
        if let shape, !bigger, !smaller { kind = { .shape($0, $1, shape) } }
        else if bigger || smaller { kind = { .size($0, $1, bigger: bigger && !has(t, ["too big"]) || has(t, ["too small"]), amount) } }
        else if nudging, let way, corner == nil { kind = { .move($0, $1, way, amount) } }
        else if let place { kind = { .place($0, $1, place) } }
        else if front { kind = { .front($0, $1) } }
        else { return nil }
        guard let kind else { return nil }
        return about(t, context, target, kind)
    }

    /// "Put me on the other side": across from where it is drawn now.
    private static func otherSide(_ t: String, _ context: RoomNudgeContext, _ target: [RoomLayoutRole]) -> RoomNudgeRead? {
        guard let role = target.first ?? context.lastRole else { return nil }
        return screenFor(t, context, roles: [role]) { screen in
            let parts = context.screens[screen] ?? []
            var onLeft = false
            if let part = parts.first(where: { $0.known == role }) {
                let at = part.rect.x + part.rect.w / 2
                // Over the slides, its side is its side of the slides: beside a column they are not in the middle.
                let under = parts.first { $0.known == .screen && role != .screen && $0.rect.x <= at && at <= $0.rect.x + $0.rect.w }
                onLeft = at < under.map { $0.rect.x + $0.rect.w / 2 } ?? 0.5
            }
            return .place(screen, role, onLeft ? .right : .left)
        }
    }

    private static func half(_ command: RoomSpokenCommand) -> RoomSpokenCommand {
        switch command {
        case .move(let s, let r, let way, let share): return .move(s, r, way.back, share / 2)
        case .size(let s, let r, let bigger, let share): return .size(s, r, bigger: !bigger, share / 2)
        default: return command
        }
    }

    /// The parts named, in the order said. "The audience screen" names a screen, not the shared screen.
    static func parts(_ t: String) -> [RoomLayoutRole] {
        var text = t
        for (phrase, _) in screenNames { text = text.replacingOccurrences(of: " \(phrase) ", with: " ~ ") }
        var found: [(Int, RoomLayoutRole)] = []
        for (phrase, role) in names {
            while let range = text.range(of: " \(phrase) ") {
                found.append((text.distance(from: text.startIndex, to: range.lowerBound), role))
                text.replaceSubrange(range, with: " " + String(repeating: "#", count: phrase.count) + " ")
            }
        }
        var out: [RoomLayoutRole] = []
        // "Move me": the only "me" that is a part is one with nothing better.
        for (_, role) in found.sorted(by: { $0.0 < $1.0 }) where !out.contains(role) { out.append(role) }
        return out
    }

    // MARK: Which screen, which part

    private static func named(screens t: String, _ context: RoomNudgeContext) -> [RoomLiveScreen]? {
        let there = RoomLiveScreen.allCases.filter { context.screens[$0] != nil && $0.movable }
        if has(t, ["both", "both screens", "everywhere"]) { return there }
        var out: [RoomLiveScreen] = []
        var rest = t
        for (phrase, screen) in screenNames where rest.contains(" \(phrase) ") {
            // "My second screen" is not also "second screen".
            rest = rest.replacingOccurrences(of: " \(phrase) ", with: " ~ ")
            if !out.contains(screen) { out.append(screen) }
        }
        return out.isEmpty ? nil : out
    }

    private static func askScreen(_ choices: [RoomLiveScreen], _ context: RoomNudgeContext,
                                  _ make: (RoomLiveScreen) -> RoomSpokenCommand) -> RoomNudgeRead {
        func said(_ s: RoomLiveScreen) -> String {
            guard s.isDisplay else { return "the " + s.title.lowercased() }
            let title = context.title(s)
            return title.hasPrefix("My ") ? "my " + title.dropFirst(3) : title
        }
        let both = "\(said(choices[0])) or \(said(choices[1]))?"
        return .ask(RoomNudgeQuestion(words: both.prefix(1).uppercased() + both.dropFirst(),
                                      options: choices.map { .init(title: context.title($0), commands: [make($0)]) }))
    }

    /// For a change to a whole picture ("switch the sides").
    private static func screenOnly(_ t: String, _ context: RoomNudgeContext, _ make: (RoomLiveScreen) -> RoomSpokenCommand) -> RoomNudgeRead? {
        if let named = named(screens: t, context) { return .commands(named.filter(\.movable).map(make)) }
        let movable = RoomLiveScreen.allCases.filter { (context.screens[$0]?.count ?? 0) > 1 && $0.movable }
        var choices = context.lastScreens.filter(movable.contains)
        if choices.isEmpty { choices = movable }
        if choices.count == 1 { return .commands([make(choices[0])]) }
        return choices.isEmpty ? nil : askScreen(Array(choices.prefix(2)), context, make)
    }

    /// The screen for a change to these parts.
    private static func screenFor(_ t: String, _ context: RoomNudgeContext, roles: [RoomLayoutRole],
                                  _ make: (RoomLiveScreen) -> RoomSpokenCommand) -> RoomNudgeRead? {
        let holding = RoomLiveScreen.allCases.filter { screen in
            screen.movable && roles.allSatisfy { role in context.screens[screen]?.contains { $0.known == role } == true }
        }
        if let named = named(screens: t, context) {
            let on = named.filter(holding.contains)
            return on.isEmpty ? nil : .commands(on.map(make))
        }
        var choices = context.lastScreens.filter(holding.contains)
        if choices.isEmpty { choices = holding }
        if choices.count == 1 { return .commands([make(choices[0])]) }
        return choices.isEmpty ? nil : askScreen(Array(choices.prefix(2)), context, make)
    }

    private static func about(_ t: String, _ context: RoomNudgeContext, _ target: [RoomLayoutRole],
                              _ make: (RoomLiveScreen, RoomLayoutRole) -> RoomSpokenCommand) -> RoomNudgeRead? {
        // "The left one": by where it is drawn now.
        if let side = [("left one", RoomLiveDirection.left), ("right one", .right), ("top one", .up), ("bottom one", .down)]
            .first(where: { t.contains(" \($0.0) ") })?.1 {
            let screens = named(screens: t, context) ?? context.lastScreens.filter { context.screens[$0] != nil }
            guard screens.count == 1, let parts = context.screens[screens[0]], parts.count > 1 else { return nil }
            func key(_ p: RoomLayoutPart) -> Double {
                switch side {
                case .left: return p.rect.x + p.rect.w / 2
                case .right: return -(p.rect.x + p.rect.w / 2)
                case .up: return p.rect.y + p.rect.h / 2
                case .down: return -(p.rect.y + p.rect.h / 2)
                }
            }
            let sorted = parts.sorted { key($0) < key($1) }
            guard let role = sorted[0].known else { return nil }
            if abs(key(sorted[0]) - key(sorted[1])) < 0.02, let other = sorted[1].known {
                return askParts(screens[0], [role, other], make)
            }
            return .commands([make(screens[0], role)])
        }
        if let role = target.first {
            return screenFor(t, context, roles: [role]) { make($0, role) }
        }
        // "This", "that": what is pointed at. Else what was changed last.
        if has(t, ["this", "that", "here"]), let spot = context.pointed { return .commands([make(spot.screen, spot.role)]) }
        if let role = context.lastRole {
            return screenFor(t, context, roles: [role]) { make($0, role) }
        }
        if let spot = context.pointed { return .commands([make(spot.screen, spot.role)]) }
        // The only thing it can be, else ask.
        let screens = named(screens: t, context) ?? context.lastScreens.filter { context.screens[$0]?.isEmpty == false }
        guard let screen = screens.first, let parts = context.screens[screen] else { return nil }
        let roles = parts.compactMap(\.known)
        if screens.count == 1 && roles.count == 1 { return .commands([make(screen, roles[0])]) }
        if screens.count > 1 { return askScreen(Array(screens.prefix(2)), context) { make($0, roles[0]) } }
        return roles.count > 1 ? askParts(screen, Array(roles.prefix(3)), make) : nil
    }

    static func partName(_ role: RoomLayoutRole) -> String {
        switch role {
        case .screen: return "Your screen"
        case .me: return "You"
        case .question: return "Questions"
        case .everyone: return "Gallery"
        case .talking: return "Speaker"
        case .next: return "Second speaker"
        default: return role.title
        }
    }

    private static func askParts(_ screen: RoomLiveScreen, _ roles: [RoomLayoutRole],
                                 _ make: (RoomLiveScreen, RoomLayoutRole) -> RoomSpokenCommand) -> RoomNudgeRead {
        let names = roles.map { partName($0) }
        return .ask(RoomNudgeQuestion(words: "Which one: \(names.joined(separator: " or ").lowercased())?",
                                      options: zip(names, roles).map { .init(title: $0, commands: [make(screen, $1)]) }))
    }
}
