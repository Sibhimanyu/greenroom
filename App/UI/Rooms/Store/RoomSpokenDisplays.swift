//
//  RoomSpokenDisplays.swift
//  Greenroom Rooms
//
//  "Describe it", live: what people call your screens ("my screen", "my monitor", "my second screen", a name you
//  gave one), and what they call a device ("the Dell", "the left one", "the TV"). Only screens are drawn and named;
//  a device's words are read as the screen it was given (`RoomScreenRoles`). Pure.
//

import Foundation

/// One display, plugged in or remembered by the room.
struct RoomSpokenDisplay: Equatable {
    var identity: ScreenIdentity
    var isHere = true
    /// Its left edge and its size, as macOS arranges them. Zero for one that is away.
    var x = 0.0, width = 0.0, height = 0.0
    var id: String { identity.uuid }
    var name: String { identity.displayName }
}

enum RoomSpokenDisplays {
    /// Your screens on the page: a slot for each of `RoomScreenRoles.ids`.
    static let slots: [RoomLiveScreen] = [.display, .display2, .display3, .display4]
    static func slot(_ id: String) -> RoomLiveScreen { slots[RoomScreenRoles.ids.firstIndex(of: id) ?? 0] }
    static func id(_ slot: RoomLiveScreen) -> String? { slots.firstIndex(of: slot).map { RoomScreenRoles.ids[$0] } }

    static var onlyThese: String {
        let names = RoomMineLayouts.roles.map { role -> String in
            switch role {
            case .everyone: return "the gallery"
            case .talking: return "the active speaker"
            case .screen: return "the recording"
            case .list: return "the list of participants"
            case .question: return "questions"
            default: return role.title.lowercased()
            }
        }
        return "A screen of yours can show " + RoomSetupRules.sentence(names).replacingOccurrences(of: "The ", with: "the ") + "."
    }
    static let onePicture = "All audience screens show the same picture."
    static func notChosen(_ device: String) -> String { "You choose what \(device) is when you plug it in." }

    /// Those here, left to right, then those only remembered.
    static func roster(_ plugged: [RoomSpokenDisplay], remembered: [ScreenAnswer]) -> [RoomSpokenDisplay] {
        var out = plugged.sorted { $0.x < $1.x }
        out += remembered.filter { answer in !out.contains { $0.id == answer.identity.uuid } }
            .map { RoomSpokenDisplay(identity: $0.identity, isHere: false) }
        return out
    }

    /// One thing said that means a screen or a device: which it could be, and the words that said it.
    struct Reference: Equatable {
        /// Places in the list: of devices, or of your screens. A place past the end is a new screen.
        var meant: [Int]
        var range: Range<String.Index>
    }

    private static func find(_ pattern: String, in text: String, _ meant: () -> [Int], into out: inout [Reference]) {
        var from = text.startIndex
        while let range = text.range(of: "(?<= )(?:\(pattern))(?= )", options: .regularExpression, range: from..<text.endIndex) {
            from = range.upperBound
            if out.contains(where: { $0.range.overlaps(range) }) { continue }
            out.append(Reference(meant: meant(), range: range))
        }
    }

    // MARK: Devices

    private static let generic: Set = ["display", "monitor", "screen", "the", "hd", "fhd", "uhd", "qhd", "4k", "led", "lcd",
                                       "built", "in", "retina", "color", "colour", "tv", "one", "my", "inc", "ultra", "wide",
                                       "pro", "a", "of", "and", "on"]

    /// The words of its name that tell it from the rest: "dell", "benq".
    static func tokens(_ name: String) -> [String] {
        RoomNudgeWords.words(name).filter { $0.count > 1 && !generic.contains($0) && $0.contains(where: \.isLetter) }
    }

    private static let article = "(?:(?:the|my|that|this) )?"

    /// Every device meant in `text` (" words as `RoomNudgeWords.words` has them "), in the order said. A device is
    /// meant by its name, or by where or what it is among those plugged in. "My monitor" is a screen, not a device.
    static func devices(_ text: String, _ roster: [RoomSpokenDisplay]) -> [Reference] {
        var out: [Reference] = []
        guard !roster.isEmpty else { return out }
        let every = Array(roster.indices)
        let here = every.filter { roster[$0].isHere }
        func add(_ pattern: String, _ meant: @autoclosure () -> [Int]) { find(pattern, in: text, meant, into: &out) }
        func called(_ keep: (RoomSpokenDisplay) -> Bool) -> [Int] { every.filter { keep(roster[$0]) } }
        /// The furthest of those here by `key`; all of them when two tie.
        func most(_ key: (RoomSpokenDisplay) -> Double) -> [Int] {
            guard let top = here.map({ key(roster[$0]) }).max() else { return [] }
            return here.filter { key(roster[$0]) == top }
        }
        let noun = "(?:one|display|monitor|screen|tv)"
        for (i, display) in roster.enumerated().sorted(by: { $0.element.name.count > $1.element.name.count }) {
            let whole = RoomNudgeWords.words(display.name).joined(separator: " ")
            guard !tokens(display.name).isEmpty || whole.contains("tv") else { continue }
            add("\(article)\(NSRegularExpression.escapedPattern(for: whole))(?: \(noun))?",
                called { $0.name == display.name }.count > 1 ? called { $0.name == display.name } : [i])
        }
        for token in Set(roster.flatMap { tokens($0.name) }).sorted(by: { $0.count > $1.count }) {
            add("\(article)\(NSRegularExpression.escapedPattern(for: token))(?: \(noun))?", called { tokens($0.name).contains(token) })
        }
        guard here.count > 1 else { return out.sorted { $0.range.lowerBound < $1.range.lowerBound } }
        add("(?:the |that )(?:left|leftmost)(?: hand)?(?: side)? \(noun)|(?:the |that )\(noun) on the left", most { -$0.x })
        add("(?:the |that )(?:right|rightmost)(?: hand)?(?: side)? \(noun)|(?:the |that )\(noun) on the right", most { $0.x })
        add("(?:the |that )(?:middle|centre|center) (?:one|display|monitor)", {
            let order = here.sorted { roster[$0].x < roster[$1].x }
            return order.count % 2 == 1 ? [order[order.count / 2]] : every
        }())
        // "The big screen" is the audience's.
        add("(?:the |that )(?:big|biggest|large|largest|bigger|larger) (?:one|display|monitor)", most { $0.width * $0.height })
        add("(?:the |that )(?:small|smallest|little|smaller) (?:one|display|monitor)", most { -($0.width * $0.height) })
        add("(?:the |that )(?:vertical|portrait|upright|tall|sideways) \(noun)", called { $0.height > $0.width })
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    // MARK: Your screens

    /// What is known of your screens when the words are read.
    struct Mine: Equatable {
        var screens: [RoomMyScreen]
        /// The page draws them: else none has been asked for.
        var drawn: Bool
        /// The first was asked for as "a second screen", so "my second screen" still means it.
        var secondIsFirst = false
        var talked: Int? = nil
        var count: Int { drawn ? screens.count : 0 }
    }

    private static let thing = "(?:screen|monitor|display)"
    private static let own = "(?:(?:a|my|the) (?:own )?)?"

    /// Every screen of yours meant in `text`. "My screen" is one only where the words can mean nothing else: it is
    /// also what people call the thing they share.
    static func screens(_ text: String, _ mine: Mine) -> [Reference] {
        var out: [Reference] = []
        let n = mine.count
        let all = Array(0..<max(n, 1))
        func add(_ pattern: String, _ meant: @autoclosure () -> [Int]) { find(pattern, in: text, meant, into: &out) }
        for (i, screen) in mine.screens.enumerated() where i < n {
            guard let name = screen.name else { continue }
            let words = RoomNudgeWords.words(name).joined(separator: " ")
            if !words.isEmpty { add("\(own)\(NSRegularExpression.escapedPattern(for: words))", [i]) }
        }
        /// The one at that place, else the next there can be.
        func place(_ i: Int) -> [Int] { [min(i, n, RoomScreenRoles.most - 1)] }
        let plain = mine.screens.first?.name == nil || n < 2 ? [0] : all
        add("(?:both (?:of )?)?my (?:two |other two )?(?:screens|monitors|displays)|both (?:screens|monitors|displays)", all)
        add("\(own)fourth (?:private )?\(thing)(?: for me)?", place(3))
        add("\(own)third (?:private )?\(thing)(?: for me)?", place(2))
        add("\(own)second (?:private )?\(thing)(?: for me)?", place(n == 1 && mine.secondIsFirst ? 0 : 1))
        add("(?:my |the )?other (?:private )?(?:screen|monitor|display|one)(?: for me)?", {
            let rest = all.filter { $0 != mine.talked }
            if n < 2 { return place(1) }
            return mine.talked != nil && rest.count == 1 ? rest : rest
        }())
        add("(?:another|one more|an extra|a new) (?:private )?\(thing)(?: for me)?", place(n))
        add("my (?:own )?(?:private \(thing)|monitor|display)(?: for me)?|my own screen", plain)
        add("\(own)(?:extra )?private \(thing)(?: for me)?|\(own)\(thing) (?:just |only )?for (?:me|myself)(?: only)?|my screen (?:just |only )?for me",
            n < 2 ? [0] : mine.talked.map { [$0] } ?? all)
        add("(?<=^ )(?:just|only) for me", [0])
        // "On my screen" is a place; "what is on my screen" is the thing being shared.
        if text.range(of: " (what is|whats|what s|is|see|sees|everything|anything) on my screen ", options: .regularExpression) == nil {
            add("(?<=(?: on| onto| to| in| into| as) )my screen", plain)
        }
        add("my screen(?= (?:is |should be |should look )?(?:the )?same (?:thing )?as )", plain)
        // "My screen should have the chat": it is given other things to hold.
        let holds = "my screen(?= (?:(?:should|can|will|could) )?(?:have|has|show|shows|get|gets|need|needs|is for|with)(?: (?:the|a|my|just|only|some))* (?:chat|chats|messages|question|questions|gallery|grid|everyone|everybody|people|faces|speaker|participant|participants|list|names|recording|who) )"
        add(holds, plain)
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// The screens of yours `text` names: what a model may answer for. The audience screen\u{2019}s and the
    /// recording\u{2019}s are not among them.
    static func named(_ text: String) -> Set<RoomLiveScreen> {
        let all = Mine(screens: RoomScreenRoles.ids.map { RoomMyScreen(id: $0) }, drawn: true)
        var out: Set<RoomLiveScreen> = []
        for found in screens(text, all) {
            // "Another screen" is any after the first.
            let another = text[found.range].range(of: "another|one more|extra|new", options: .regularExpression) != nil
            out.formUnion(another ? Array(slots.dropFirst()) : found.meant.map { slots[$0] })
        }
        return out
    }

    // MARK: Parts, as said of a screen of yours

    /// "Take the chat off the audience screen and add it on mine": "it" is the chat, on whichever screen. Only where
    /// the words before it in the same sentence speak of one part and no other.
    static func pointed(_ sentence: String) -> String {
        let pointing = "\\b(add|put|show|place|move|want|have|keep|give me) (it|them|that)(?=$| *[,.]| (on|onto|to|in|there|too|instead|as well|and|but)\\b)"
        guard let found = sentence.range(of: pointing, options: .regularExpression) else { return sentence }
        // A screen is no part: "my screen" is not the slides.
        let before = " " + sentence[..<found.lowerBound].replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "\\b(my|the|a) (\\w+ )?(screen|monitor|display)\\b", with: " ", options: .regularExpression)
            .split(separator: " ").joined(separator: " ") + " "
        let spoken = Set(parts(before).map(\.role))
        let names: [RoomLayoutRole: String] = [.chat: "the chat", .question: "the questions", .everyone: "the gallery",
            .talking: "the speaker", .list: "the participants", .code: "the code", .screen: "the slides", .picture: "the logo"]
        guard spoken.count == 1, let name = spoken.first.flatMap({ names[$0] }) else { return sentence }
        let verb = sentence[found].split(separator: " ").dropLast().joined(separator: " ")
        return sentence.replacingCharacters(in: found, with: verb + " " + name)
    }

    private static let partWords: [(String, RoomLayoutRole)] = [
        ("second camera", .second), ("other camera", .second), ("desk camera", .second),
        ("active speaker", .talking), ("whoever is talking", .talking), ("whos talking", .talking), ("who is talking", .talking),
        ("whoever is speaking", .talking), ("who is speaking", .talking), ("person talking", .talking),
        ("person speaking", .talking), ("speaker", .talking),
        ("recording", .screen), ("recorded picture", .screen), ("what is recorded", .screen), ("whats recorded", .screen),
        ("shared screen", .screen), ("screen share", .screen), ("my screen", .screen), ("slides", .screen), ("presentation", .screen),
        ("list of participants", .list), ("participants list", .list), ("participant list", .list), ("participants", .list),
        ("list of people", .list), ("people list", .list), ("list of names", .list), ("names", .list),
        ("who is here", .list), ("whos here", .list),
        ("everyones faces", .everyone), ("everyones video", .everyone), ("everyone", .everyone), ("everybody", .everyone),
        ("gallery", .everyone), ("grid", .everyone), ("people", .everyone), ("students", .everyone), ("faces", .everyone),
        ("chat", .chat), ("messages", .chat), ("questions", .question), ("question", .question), ("doubts", .question),
        ("qr code", .code), ("code", .code), ("picture", .picture), ("logo", .picture),
        ("my face", .me), ("my camera", .me), ("my video", .me), ("myself", .me), ("camera", .me), ("me", .me),
    ]

    /// The parts named, in the order said, with where each was said. "Show me the chat", "for me" name no part.
    static func parts(_ text: String) -> [(role: RoomLayoutRole, at: String.Index)] {
        var rest = text.replacingOccurrences(of: " (give|show|let|tell) me (?=\\S)", with: " $1 ## ", options: .regularExpression)
        rest = rest.replacingOccurrences(of: " (for|to|only|just for) me ", with: " $1 ## ", options: .regularExpression)
        var found: [(RoomLayoutRole, Int)] = []
        for (phrase, role) in partWords {
            while let range = rest.range(of: " \(phrase) ") {
                found.append((role, rest.distance(from: rest.startIndex, to: range.lowerBound)))
                rest.replaceSubrange(range, with: " " + String(repeating: "#", count: phrase.count) + " ")
            }
        }
        var out: [(role: RoomLayoutRole, at: String.Index)] = []
        for (role, at) in found.sorted(by: { $0.1 < $1.1 }) where !out.contains(where: { $0.role == role }) {
            out.append((role, rest.index(rest.startIndex, offsetBy: at)))
        }
        return out
    }
}
