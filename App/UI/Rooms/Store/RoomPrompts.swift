//
//  RoomPrompts.swift
//  Greenroom Rooms
//
//  One way to ask (`plans/rooms/UI-RULES.md`, "Ask first"): every question is a title, a line and its presses, and each
//  press says what it does. Colour, order, Return and Escape come from that kind and never from the words.
//  `server/short-link/site/rooms/rules.js` keeps the web's half; `RoomPromptTests` holds the two together.
//

import Foundation

enum RoomPressKind: String, Equatable {
    /// What the question is for: green.
    case main
    /// Ends, removes, deletes, hides or turns off something others are using: red, and never Return.
    case destructive
    /// A second thing to do.
    case other
    /// Leaves things as they are: what Escape presses.
    case wayOut
}

struct RoomPress: Equatable {
    var words: String
    var kind: RoomPressKind

    init(_ words: String, _ kind: RoomPressKind) {
        self.words = words
        self.kind = kind
    }
}

struct RoomPrompt: Equatable {
    var title: String
    var text = ""
    /// As they are answered: `order` is how they are drawn.
    var presses: [RoomPress]

    /// The way out of a question the person\u{2019}s own press brought up, and of one the app asks by itself.
    static let cancel = "Cancel"
    static let notNow = "Not now"
    /// Stopping or quitting while recording, where "Cancel" would be unclear.
    static let keepRecording = "Keep recording"

    var buttons: [String] { presses.map(\.words) }

    /// The main press, then the others, then the way out. Indices into `presses`.
    var order: [Int] {
        func rank(_ kind: RoomPressKind) -> Int { kind == .wayOut ? 2 : kind == .other ? 1 : 0 }
        return presses.indices.sorted { (rank(presses[$0].kind), $0) < (rank(presses[$1].kind), $1) }
    }

    var escape: Int? {
        presses.firstIndex { $0.kind == .wayOut } ?? (presses.count == 1 ? 0 : nil)
    }

    /// The press Return makes, or none. `keys` are a macOS alert\u{2019}s own key equivalents; without them the main
    /// press is the one asked for. A red one is never pressed: Return takes the way out instead.
    func returns(keys: [String]? = nil) -> Int? {
        let asked: Int?
        if let keys {
            asked = keys.firstIndex(of: "\r")
            guard asked != nil else { return nil }
        } else {
            // Two answers alike: Return would favour one of them.
            guard presses.filter({ $0.kind == .main }).count < 2 else { return nil }
            asked = presses.firstIndex { $0.kind == .main }
        }
        if let asked, presses.indices.contains(asked), presses[asked].kind != .destructive { return asked }
        return presses.firstIndex { $0.kind == .wayOut }
    }

    /// A macOS alert drawn as a rooms dialog: what each button was said to do, else by its place. One button is the
    /// main one; of more, the first is the main one, the last the way out and the rest others.
    static func kinds(_ said: [RoomPressKind?]) -> [RoomPressKind] {
        let hasWayOut = said.contains(.wayOut)
        return said.enumerated().map { index, kind in
            if let kind { return kind }
            if said.count > 1 && index == said.count - 1 && !hasWayOut { return .wayOut }
            return index == 0 ? .main : .other
        }
    }
}
