//
//  RoomBuildStep.swift
//  Greenroom Rooms
//
//  "Describe it": one small thing to do to the room being described. The one way from whoever understands the words
//  (an assistant, streaming a line at a time) to the page. A step is complete in itself and safe to do twice: putting
//  a part where it already is moves nothing. A part is known by its screen and role for its whole life. Pure.
//

import Foundation

enum RoomBuildStep: Equatable {
    /// The screen is wanted (empty until parts are put), or not wanted.
    case screen(RoomLiveScreen, on: Bool)
    /// The part is on that screen: arrives, or moves or grows. A nil or false field keeps what the part has.
    case put(RoomLiveScreen, RoomSpokenPicture.Item)
    case remove(RoomLiveScreen, RoomLayoutRole)
    /// The first shows what the second does.
    case copy(RoomLiveScreen, from: RoomLiveScreen)
    /// The recording is exactly what you see: nothing separate.
    case view
    /// The audience screen shows what the room itself sees.
    case room
    case share(Bool), questions(Bool)
    /// Words of theirs that could not be used. Shown only if they are theirs.
    case unclear(String)

    /// The part it is about, if one: to gather, lift or light.
    var spot: RoomLiveSpot? {
        switch self {
        case .put(let screen, let item): return RoomLiveSpot(screen: screen, role: item.role)
        case .remove(let screen, let role): return RoomLiveSpot(screen: screen, role: role)
        default: return nil
        }
    }

    /// The screen it changes.
    var screen: RoomLiveScreen? {
        switch self {
        case .screen(let s, _), .put(let s, _), .remove(let s, _), .copy(let s, _): return s
        case .view: return .recording
        case .room: return .audience
        default: return nil
        }
    }

    // MARK: A line

    static let screens: [String: RoomLiveScreen] = ["hall": .audience, "video": .recording, "mine": .display,
                                                    "mine2": .display2, "mine3": .display3, "mine4": .display4]
    static let parts: [String: RoomLayoutRole] = [
        "slides": .screen, "me": .me, "second": .second, "speaker": .talking, "people": .everyone, "list": .list,
        "chat": .chat,
        "questions": .question, "code": .code, "picture": .picture,
    ]

    /// The prompt\u{2019}s word for a part, or one a model says in its place.
    private static func part(named word: String) -> RoomLayoutRole? { parts[word] ?? RoomAssistantRules.partAliases[word] }

    static func word(_ role: RoomLayoutRole) -> String? { parts.first { $0.value == role }?.key }

    /// One line of an answer: `hall chat right small`, `video me off`, `hall off`, `share on`, `? their words`.
    /// `hall = video` (the same as) is read too, though the prompt does not offer it.
    /// Nil: not a step, and nothing is made of it.
    init?(line: String) {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 120 else { return nil }
        if text.hasPrefix("?") {
            let said = text.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: " \"\u{201C}\u{201D}"))
            guard !said.isEmpty else { return nil }
            self = .unclear(said)
            return
        }
        var words = text.lowercased().replacingOccurrences(of: "=", with: " = ").split(separator: " ").map(String.init)
        // "remove mine chat", as some write it.
        if words.count > 2 && words[0] == "remove" { words = words.dropFirst() + ["off"] }
        guard words.count >= 2 else { return nil }
        if words.count == 2, words[0] == "share" || words[0] == "ask" {
            guard words[1] == "on" || words[1] == "off" else { return nil }
            self = words[0] == "share" ? .share(words[1] == "on") : .questions(words[1] == "on")
            return
        }
        guard let screen = Self.screens[words[0]] else { return nil }
        if words.count == 2 {
            switch words[1] {
            case "on": self = .screen(screen, on: true); return
            case "off": self = .screen(screen, on: false); return
            case "view" where screen == .recording: self = .view; return
            case "room" where screen == .audience: self = .room; return
            default: break
            }
        }
        if words[1] == "=" {
            guard words.count == 3, let from = Self.screens[words[2]], from != screen else { return nil }
            self = .copy(screen, from: from)
            return
        }
        // The part may be said after its place ("big me").
        let rest = words.dropFirst()
        // On a screen of yours "recording" is the Recording panel; on the others it is not a part.
        func part(_ word: String) -> RoomLayoutRole? { Self.part(named: word) ?? (screen.isDisplay && word == "recording" ? .screen : nil) }
        guard let at = rest.firstIndex(where: { part($0) != nil }), let role = part(words[at]),
              role != .code || screen == .audience, !screen.isDisplay || RoomMineLayouts.roles.contains(role) else { return nil }
        let places = rest.indices.filter { $0 != at }.map { words[$0] }
        if [["off"], ["remove"], ["removed"], ["-"]].contains(places) {
            self = .remove(screen, role)
            return
        }
        var item = RoomSpokenPicture.Item(role: role)
        for word in places {
            switch word {
            case "left": item.across = .left
            case "right": item.across = .right
            case "top": item.up = .top
            case "bottom": item.up = .bottom
            case "middle", "centre", "center": item.across = item.across ?? .middle; item.up = item.up ?? .middle
            case "fill", "full": item.fill = true
            case "small", "narrow": item.size = .small
            case "big", "wide", "large": item.size = .big
            case "half": item.size = .half
            case "cutout" where role.isOwnCamera: item.shape = .cutout
            case "circle" where !role.isPanel: item.shape = .circle
            default: break
            }
        }
        self = .put(screen, item)
    }

    // MARK: Only what was said

    /// "The participants" are their names (`list`); a model is apt to answer with their faces.
    func meant(in said: String) -> RoomBuildStep {
        guard case .put(let screen, var item) = self, item.role == .everyone else { return self }
        let text = said.lowercased()
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        guard has("participant"), !has("faces|gallery|grid|everyone|everybody|people|students"),
              !has(RoomWordRules.participantsActing) else { return self }
        item.role = .list
        return .put(screen, item)
    }

    private static func has(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func plain(_ said: String) -> String {
        " " + said.lowercased().replacingOccurrences(of: "\u{2019}", with: "").replacingOccurrences(of: "'", with: "")
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }

    /// Nothing is refused unless the words name other screens and nothing in them can mean this one.
    private static func canMean(_ screen: RoomLiveScreen, _ text: String) -> Bool {
        var named = RoomSpokenDisplays.named(text)
        if has(" (\(RoomAssistantRules.hallWords)) ", text) { named.insert(.audience) }
        if has(" (\(RoomAssistantRules.videoWords)) ", text) { named.insert(.recording) }
        // "Recording and gallery" on a screen of yours: the panel, not the saved video.
        let panel = screen.isDisplay && has(" recording ", text) && !has(" (for|in|into) (the )?(recording|video) ", text)
        return named.isEmpty || named.contains(screen) || panel && named == [.recording]
            || has(" (\(RoomAssistantRules.everywhere)) ", text)
            || screen.isDisplay && has(" (\(RoomWordRules.speakersOwn)) ", text)
            || screen == .audience && has(" (\(RoomAssistantRules.theyWatch)) ", text)
    }

    /// The one part the fast model is known to invent: a gallery, beside the parts they did ask of that screen.
    private static func unasked(_ screen: RoomLiveScreen, _ said: String) -> Bool {
        let text = plain(said).replacingOccurrences(of: " (\(RoomAssistantRules.notFaces))(?= )", with: " ", options: .regularExpression)
        guard !has(" (\(RoomAssistantRules.faces)) ", text) else { return false }
        return said.lowercased().replacingOccurrences(of: " and ", with: ",").split { ",.;".contains($0) }.contains { clause in
            var part = plain(String(clause))
            guard canMean(screen, part) else { return false }
            // "My screen" is a screen there, not the slides.
            if screen.isDisplay {
                part = part.replacingOccurrences(of: " my (\\w+ )?(screen|monitor|display)(?= )", with: " ", options: .regularExpression)
            }
            return RoomSpokenDisplays.parts(part).contains { $0.role != .everyone }
        }
    }

    /// The model is trusted unless the words clearly say otherwise.
    func grounded(in said: String, room: RoomAssistantRoom) -> Bool {
        let text = Self.plain(said)
        func has(_ pattern: String) -> Bool { Self.has(pattern, text) }
        if let screen, !Self.canMean(screen, text) { return false }
        switch self {
        case .screen(let screen, false):
            let name = screen.isDisplay ? "my (\\w+ )?(screen|monitor|display)"
                : screen == .audience ? RoomAssistantRules.hallWords : RoomAssistantRules.videoWords
            return has(" (no|not|nothing on|without|skip|dont need|dont want|switch off|turn off|leave) (\\w+ ){0,2}(\(name)) ")
                || has(" (\(name)) (\\w+ ){0,2}(off|nothing) ")
        case .view: return has(" (see|seeing|sees|view|exactly|look|looks) ")
        case .room: return has(" room")
        case .share: return has(" (shar|screen)")
        case .questions: return has(" (question|ask|doubt)")
        case .put(let screen, _):
            // As it will be taken: "participants" is the list, whatever the model called it.
            guard case .put(_, let item) = meant(in: said), item.role == .everyone,
                  room.items[screen]?.contains(where: { $0.role == .everyone }) != true else { return true }
            return !Self.unasked(screen, said)
        case .unclear(let words):
            return words.count <= 80 && has(" " + NSRegularExpression.escapedPattern(for: words.lowercased()
                .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")) + " ")
        default: return true
        }
    }
}
