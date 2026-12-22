//
//  SceneBox.swift
//  Greenroom
//
//  What a person moves in the editor (docs/specs/studio-recording.md R148.10): a box of the scene by its ROLE ("the active
//  speaker", "Everyone", "my camera", "the shared screen"), never whoever is in it, so a change applies wherever that box
//  appears. The three layers with a file of their own stay `ComposePiece` words (`screen` is your screen and the one someone
//  else shared, `camera1` is "My camera"), saved exactly as before. The boxes that show other people are the new words.
//  Foundation and CoreGraphics only; the tests compile this file as it is.
//

import Foundation

enum SceneBox: Hashable {
    case piece(ComposePiece)
    case activeSpeaker, secondSpeaker, everyone, sharer
    /// A box the scene fixed on one person (a cast box), by Zoom id (`SpeakerDwell.owner`: you).
    case person(UInt32)

    static let camera1 = SceneBox.piece(.camera1), camera2 = SceneBox.piece(.camera2), screen = SceneBox.piece(.screen)

    /// The word saved in the take's edit file.
    var word: String {
        switch self {
        case .piece(let p): return p.rawValue
        case .activeSpeaker: return "activeSpeaker"
        case .secondSpeaker: return "secondSpeaker"
        case .everyone: return "everyone"
        case .sharer: return "sharer"
        case .person(let id): return "person.\(id)"
        }
    }

    /// Nil for a word this version does not know: the edit is then kept as written, never drawn as something else.
    init?(word: String) {
        if let p = ComposePiece(rawValue: word) { self = .piece(p); return }
        switch word {
        case "activeSpeaker": self = .activeSpeaker
        case "secondSpeaker": self = .secondSpeaker
        case "everyone": self = .everyone
        case "sharer": self = .sharer
        default:
            guard word.hasPrefix("person."), let id = UInt32(word.dropFirst(7)) else { return nil }
            self = .person(id)
        }
    }

    /// The layer with its own file, when this box is one.
    var piece: ComposePiece? { if case .piece(let p) = self { return p }; return nil }
    var isCamera: Bool { piece?.isCamera == true }

    /// One person at a time is in it, so someone else can be shown there (R148.11).
    var holdsOnePerson: Bool {
        switch self {
        case .activeSpeaker, .secondSpeaker, .sharer, .person, .piece(.camera1): return true
        case .everyone, .piece: return false
        }
    }

    var title: String { title() }

    /// `meeting`: a meeting take calls your one camera "My camera", as its scenes did.
    func title(meeting: Bool = false, names: [UInt32: String] = [:]) -> String {
        switch self {
        case .piece(.camera1): return meeting ? "My camera" : ComposePiece.camera1.title
        case .piece(let p): return p.title
        case .activeSpeaker: return "Active speaker"
        case .secondSpeaker: return "Second speaker"
        case .everyone: return "Everyone"
        case .sharer: return "Sharer\u{2019}s camera"
        case .person(let id):
            if id == SpeakerDwell.owner { return "Your box" }
            return names[id].map { "\($0)\u{2019}s box" } ?? "A person\u{2019}s box"
        }
    }

    /// The box of the scene a recorded box is. Nil for the chat, the reactions and "Me" (a whole scene, not a box in one).
    static func of(_ box: ProgramLayoutSnapshot.Box) -> SceneBox? {
        // The editor stamps the answer before it changes who is in a box.
        if let word = box.target { return SceneBox(word: word) }
        if TakeEditRules.isScreen(box) || (box.role == "share" && box.sources.contains("share")) { return .screen }
        if let p = TakeComposeRules.piece(of: box) { return .piece(p) }
        let fixed = box.cast.map(SceneBox.person)
        switch box.role {
        case "activeSpeaker": return fixed ?? .activeSpeaker
        case "secondSpeaker": return fixed ?? .secondSpeaker
        case "sharer": return fixed ?? .sharer
        case "everyoneGrid": return .everyone
        default: return nil
        }
    }
}

// MARK: - Who a box shows (R148.11)

/// A person as an edit saves them: "you", or "person.<Zoom id>".
enum SceneWho {
    static let you = "you"
    static func word(person id: UInt32) -> String { "person.\(id)" }

    static func id(_ word: String) -> UInt32? {
        word.hasPrefix("person.") ? UInt32(word.dropFirst(7)) : nil
    }

    static func isValid(_ word: String) -> Bool { word == you || id(word) != nil }

    /// The layout's word for the source.
    static func source(_ word: String) -> String? {
        if word == you { return "ownerCamera" }
        return id(word).map { "person(\($0))" }
    }

    /// The person a layout source word is; nil for a screen.
    static func word(source: String) -> String? {
        if source == "ownerCamera" { return you }
        return TakeMeetingTrack.personID(source).map(word(person:))
    }
}
