//
//  RoomSpokenCommand.swift
//  Greenroom Rooms
//
//  "Describe it", live: one thing to do to the room being described, one per line, as plain as a tool call
//  (plans/rooms/briefs/day-27-live-describe.md). One table is the list, the parser and the tools' description, so any
//  model is told the same and read the same. A line that does not parse is dropped and counted, never guessed. Pure.
//

import Foundation

/// The screens the page can show.
enum RoomLiveScreen: String, CaseIterable {
    /// A screen of yours each, up to four (`RoomSpokenDisplays.slots`).
    case recording, audience, display, display2, display3, display4, laptop

    var title: String {
        switch self {
        case .recording: return "Recording"
        case .audience: return "Audience screen"
        case .display: return RoomScreenRoles.titles[0]
        case .display2: return RoomScreenRoles.titles[1]
        case .display3: return RoomScreenRoles.titles[2]
        case .display4: return RoomScreenRoles.titles[3]
        case .laptop: return "Presenter\u{2019}s laptop"
        }
    }

    var isDisplay: Bool { RoomSpokenDisplays.slots.contains(self) }
    /// The two whose parts the descriptions place (`RoomSpokenPicture`).
    var pictured: Bool { self == .recording || self == .audience }
    /// Every screen with parts that can be moved.
    var movable: Bool { pictured || isDisplay }
}

enum RoomLiveDirection: String, CaseIterable {
    case left, right, up, down
    var back: RoomLiveDirection { [.left: .right, .right: .left, .up: .down, .down: .up][self]! }
}

enum RoomLivePlace: String, CaseIterable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight, middle, full
}

/// How far, as a share of the picture's width.
enum RoomLiveAmount {
    static let little = 0.05, usual = 0.1, lot = 0.2
    static func word(_ share: Double) -> String { share == little ? "little" : share == lot ? "lot" : "" }
    static func share(_ word: String) -> Double { word == "little" ? little : word == "lot" ? lot : usual }
}

enum RoomSpokenCommand: Equatable {
    case show(RoomLiveScreen), hide(RoomLiveScreen)
    case put(RoomLiveScreen, RoomLayoutRole), take(RoomLiveScreen, RoomLayoutRole)
    case copy(RoomLiveScreen, RoomLiveScreen)
    case set(Switch, Bool), countdown(Int), background(String)
    case move(RoomLiveScreen, RoomLayoutRole, RoomLiveDirection, Double)
    case size(RoomLiveScreen, RoomLayoutRole, bigger: Bool, Double)
    case swap(RoomLiveScreen, RoomLayoutRole, RoomLayoutRole)
    case mirror(RoomLiveScreen)
    case place(RoomLiveScreen, RoomLayoutRole, RoomLivePlace)
    case shape(RoomLiveScreen, RoomLayoutRole, LayerShape)
    case front(RoomLiveScreen, RoomLayoutRole)
    case undo
    case unclear(String)
    /// Their words, for the screen they were asked to pick. Not in the table: no model says it.
    case onDisplay(RoomLiveScreen, String)

    enum Switch: String, CaseIterable { case questions, share, record, guests }

    /// A change to where things are, which "more" and "too much" can follow.
    var isNudge: Bool {
        switch self {
        case .move, .size: return true
        default: return false
        }
    }

    /// The screen and part it is about.
    var spot: RoomLiveSpot? {
        switch self {
        case .put(let s, let r), .take(let s, let r), .move(let s, let r, _, _), .size(let s, let r, _, _),
             .place(let s, let r, _), .shape(let s, let r, _), .front(let s, let r), .swap(let s, let r, _):
            return RoomLiveSpot(screen: s, role: r)
        default: return nil
        }
    }
}

/// A part of a screen: what is under the pointer, or was talked about last.
struct RoomLiveSpot: Equatable, Hashable {
    var screen: RoomLiveScreen
    var role: RoomLayoutRole
}

// MARK: - The one table

extension RoomSpokenCommand {
    struct Spec {
        var verb: String
        /// Each argument: what it is, and the words it may be. Empty: any words.
        var args: [(name: String, words: [String])]
        var optional: (name: String, words: [String])? = nil
        var help: String
    }

    private static let screenWords = RoomLiveScreen.allCases.map(\.rawValue)
    private static let partWords = RoomLayoutRole.allCases.map(\.rawValue)
    private static let onOff = ["on", "off"]
    private static let how = ("amount", ["little", "lot"])

    static let table: [Spec] = [
        .init(verb: "show", args: [("screen", screenWords)], help: "a screen is wanted"),
        .init(verb: "hide", args: [("screen", screenWords)], help: "a screen is not wanted"),
        .init(verb: "put", args: [("screen", screenWords), ("part", partWords)], help: "that screen shows the part"),
        .init(verb: "take", args: [("screen", screenWords), ("part", partWords)], help: "that screen no longer shows it"),
        .init(verb: "copy", args: [("from", screenWords), ("to", screenWords)], help: "the second shows what the first does"),
        .init(verb: "set", args: [("setting", Switch.allCases.map(\.rawValue)), ("value", onOff)], help: "a switch"),
        .init(verb: "countdown", args: [("seconds", [])], help: "seconds counted before a recording"),
        .init(verb: "background", args: [("choice", [])], help: "blur, normal or a picture\u{2019}s name"),
        .init(verb: "move", args: [("screen", screenWords), ("part", partWords), ("way", RoomLiveDirection.allCases.map(\.rawValue))],
              optional: how, help: "nudge a part"),
        .init(verb: "size", args: [("screen", screenWords), ("part", partWords), ("way", ["bigger", "smaller"])],
              optional: how, help: "resize a part"),
        .init(verb: "swap", args: [("screen", screenWords), ("part", partWords), ("part", partWords)], help: "two parts change places"),
        .init(verb: "mirror", args: [("screen", screenWords)], help: "switch the sides"),
        .init(verb: "place", args: [("screen", screenWords), ("part", partWords), ("where", RoomLivePlace.allCases.map(\.rawValue))],
              help: "put a part at a side, a corner, the middle, or make it fill"),
        .init(verb: "shape", args: [("screen", screenWords), ("part", partWords), ("shape", ["circle", "rounded", "square"])],
              help: "a part\u{2019}s shape"),
        .init(verb: "front", args: [("screen", screenWords), ("part", partWords)], help: "bring a part in front"),
        .init(verb: "undo", args: [], help: "take back the last change"),
        .init(verb: "unclear", args: [("words", [])], help: "a wish that no other line says"),
    ]

    /// What a model is told it may say.
    static var toolDescription: String {
        table.map { spec in
            var line = spec.verb
            for arg in spec.args { line += " <" + (arg.words.isEmpty ? arg.name : arg.words.joined(separator: "|")) + ">" }
            if let optional = spec.optional { line += " [" + optional.words.joined(separator: "|") + "]" }
            return line + "  (\(spec.help))"
        }.joined(separator: "\n")
    }

    /// One line. Nil: not a command, and nothing is made of it.
    static func parse(_ line: String) -> RoomSpokenCommand? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        var words = text.split(separator: " ").map(String.init)
        guard let verb = words.first?.lowercased(), let spec = table.first(where: { $0.verb == verb }) else { return nil }
        words.removeFirst()
        if verb == "unclear" {
            let said = text.dropFirst(verb.count).trimmingCharacters(in: CharacterSet(charactersIn: " \"\u{201C}\u{201D}"))
            return said.isEmpty ? nil : .unclear(said)
        }
        guard words.count >= spec.args.count, words.count <= spec.args.count + (spec.optional == nil ? 0 : 1) else { return nil }
        for (word, arg) in zip(words, spec.args) where !arg.words.isEmpty && !arg.words.contains(word) { return nil }
        if words.count > spec.args.count, spec.optional?.words.contains(words[words.count - 1]) != true { return nil }
        func screen(_ i: Int) -> RoomLiveScreen { RoomLiveScreen(rawValue: words[i])! }
        func part(_ i: Int) -> RoomLayoutRole { RoomLayoutRole(rawValue: words[i])! }
        let amount = RoomLiveAmount.share(words.count > spec.args.count ? words[words.count - 1] : "")
        switch verb {
        case "show": return .show(screen(0))
        case "hide": return .hide(screen(0))
        case "put": return .put(screen(0), part(1))
        case "take": return .take(screen(0), part(1))
        case "copy": return .copy(screen(0), screen(1))
        case "set": return .set(Switch(rawValue: words[0])!, words[1] == "on")
        case "countdown": return Int(words[0]).flatMap { (0...60).contains($0) ? .countdown($0) : nil }
        case "background": return .background(words[0])
        case "move": return .move(screen(0), part(1), RoomLiveDirection(rawValue: words[2])!, amount)
        case "size": return .size(screen(0), part(1), bigger: words[2] == "bigger", amount)
        case "swap": return .swap(screen(0), part(1), part(2))
        case "mirror": return .mirror(screen(0))
        case "place": return .place(screen(0), part(1), RoomLivePlace(rawValue: words[2])!)
        case "shape": return .shape(screen(0), part(1), words[2] == "square" ? .rectangle : LayerShape(rawValue: words[2])!)
        case "front": return .front(screen(0), part(1))
        case "undo": return .undo
        default: return nil
        }
    }

    /// The command as its line; `parse` reads it back.
    var line: String {
        func amount(_ share: Double) -> String { let w = RoomLiveAmount.word(share); return w.isEmpty ? "" : " " + w }
        switch self {
        case .show(let s): return "show \(s.rawValue)"
        case .hide(let s): return "hide \(s.rawValue)"
        case .put(let s, let r): return "put \(s.rawValue) \(r.rawValue)"
        case .take(let s, let r): return "take \(s.rawValue) \(r.rawValue)"
        case .copy(let a, let b): return "copy \(a.rawValue) \(b.rawValue)"
        case .set(let what, let on): return "set \(what.rawValue) \(on ? "on" : "off")"
        case .countdown(let n): return "countdown \(n)"
        case .background(let b): return "background \(b)"
        case .move(let s, let r, let d, let a): return "move \(s.rawValue) \(r.rawValue) \(d.rawValue)\(amount(a))"
        case .size(let s, let r, let bigger, let a):
            return "size \(s.rawValue) \(r.rawValue) \(bigger ? "bigger" : "smaller")\(amount(a))"
        case .swap(let s, let a, let b): return "swap \(s.rawValue) \(a.rawValue) \(b.rawValue)"
        case .mirror(let s): return "mirror \(s.rawValue)"
        case .place(let s, let r, let p): return "place \(s.rawValue) \(r.rawValue) \(p.rawValue)"
        case .shape(let s, let r, let shape):
            return "shape \(s.rawValue) \(r.rawValue) \(shape == .rectangle ? "square" : shape.rawValue)"
        case .front(let s, let r): return "front \(s.rawValue) \(r.rawValue)"
        case .undo: return "undo"
        case .unclear(let words): return "unclear \"\(words)\""
        case .onDisplay(let s, let words): return "onDisplay \(s.rawValue) \(words)"
        }
    }
}
