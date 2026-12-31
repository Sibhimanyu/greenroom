//
//  RoomSpokenDraft+Devices.swift
//  Greenroom Rooms
//
//  "Describe it", live: a device named in a sentence is read as the screen it was given, so nothing after this knows
//  of devices. One that was given none says so, and what was said of it stays out. "Call it Chat screen" names a
//  screen of yours. Pure.
//

import Foundation

extension RoomSpokenDraft {
    /// A device named, and the screen it has.
    struct DeviceSaid: Equatable {
        var name: String
        var role: RoomScreenRole
    }

    /// A sentence with every device put in its screen\u{2019}s words.
    struct Roles: Equatable {
        var text: String
        var said: [DeviceSaid] = []
        /// Devices named that have no screen: what was said of them is left out.
        var refused: [String] = []
        /// "Make the Dell the audience screen": the display is given another.
        var give: [RoomChange] = []
        var notice: String? = nil
    }

    static func padded(_ text: String) -> String { " " + RoomNudgeWords.words(text).joined(separator: " ") + " " }

    static func has(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "(?<= )(?:\(pattern))(?= )", options: .regularExpression) != nil
    }

    private static func clauses(_ sentence: String, _ pattern: String) -> [String] {
        sentence.replacingOccurrences(of: pattern, with: "|", options: .regularExpression).split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The words a screen is put into, so they can mean nothing else.
    private static func words(for role: RoomScreenRole, _ mine: [RoomMyScreen]) -> String {
        switch role {
        case .audience: return "the audience screen"
        case .mine(let id):
            let at = mine.firstIndex { $0.id == id } ?? 0
            return ["my private screen", "my second screen", "my third screen", "my fourth screen"][min(at, 3)]
        case .nothing: return ""
        }
    }

    /// The device\u{2019}s words as they were written, with "the".
    private static func called(_ words: String, in original: String) -> String {
        var said = words.split(separator: " ").map(String.init)
        if let first = said.first, ["the", "my", "that", "this"].contains(first) { said.removeFirst() }
        if said.count > 1, let last = said.last, ["one", "display", "monitor", "screen"].contains(last) { said.removeLast() }
        let plain = said.joined(separator: " ")
        let found = original.range(of: plain, options: .caseInsensitive).map { String(original[$0]) }
        return "the " + (found ?? plain)
    }

    func asRoles(_ sentence: String, original: String, _ room: SavedRoom) -> Roles {
        let roster = RoomSpokenDisplays.roster(facts.displays, remembered: room.setup?.screens ?? [])
        var out = Roles(text: sentence)
        guard !roster.isEmpty, !RoomSpokenDisplays.devices(Self.padded(sentence), roster).isEmpty else { return out }
        let mine = (room.setup ?? RoomSetup()).myScreens
        func role(_ i: Int) -> RoomScreenRole? {
            guard let answer = room.setup?.screens.first(where: { $0.identity.uuid == roster[i].id }), answer.show != .nothing
            else { return nil }
            if case .mine(let id) = answer.given { return .mine(id.isEmpty ? RoomScreenRoles.ids[0] : id) }
            return answer.given
        }
        /// One group at a time: a clause with no screen of its own goes with the one before.
        var groups: [(text: String, refused: Bool)] = []
        var waiting = ""
        for clause in Self.clauses(sentence, "(?i),|;| and then | then | and | but ") {
            var t = Self.padded(clause)
            let found = RoomSpokenDisplays.devices(t, roster)
            var anchored: Bool? = RoomNudgeWords.screenNames.contains { t.contains(" \($0.0) ") } ? false : nil
            var refused = false
            for reference in found.reversed() {
                let roles = Set(reference.meant.compactMap(role))
                let name = Self.called(String(t[reference.range]), in: original)
                guard roles.count == 1, let one = roles.first, reference.meant.allSatisfy({ role($0) != nil }) else {
                    refused = true
                    if !out.refused.contains(name) { out.refused.insert(name, at: 0) }
                    continue
                }
                // "Make the Dell the audience screen", "use the Dell as my screen".
                let before = String(t[..<reference.range.lowerBound]), after = String(t[reference.range.upperBound...])
                if reference.meant.count == 1, Self.has(before + " ", "make|use|turn"),
                   after.range(of: "^ (as |into )?(the )?(audience( screen| display)?|my (private |second |third )?screen) ",
                               options: .regularExpression) != nil {
                    let next: RoomScreenRole = after.contains("audience") ? .audience
                        : .mine(RoomScreenRoles.ids[after.contains("second") ? 1 : after.contains("third") ? 2 : 0])
                    out.give.append(.displayRole(roster[reference.meant[0]].identity, next))
                    out.said.append(DeviceSaid(name: name, role: next))
                    t = " "
                    break
                }
                out.said.insert(DeviceSaid(name: name, role: one), at: 0)
                t.replaceSubrange(reference.range, with: Self.words(for: one, mine))
                anchored = false
            }
            if refused { anchored = true }
            let text = t.trimmingCharacters(in: .whitespaces)
            if let anchored {
                if let last = groups.indices.last, groups[last].refused == anchored { groups[last].text += ", " + waiting + text }
                else { groups.append((waiting + text, anchored)) }
                waiting = ""
            } else if let last = groups.indices.last {
                groups[last].text += ", " + text
            } else {
                waiting += text + ", "
            }
        }
        out.text = groups.isEmpty ? waiting : groups.filter { !$0.refused }.map(\.text).joined(separator: ", ")
        if let name = out.refused.first { out.notice = RoomSpokenDisplays.notChosen(name) }
        // Audience displays keep one picture.
        let audience = out.said.filter { $0.role == .audience }
        let all = Self.padded(sentence)
        if out.give.isEmpty && !audience.isEmpty && (Self.has(all, "different|something else")
            || Set(audience.map(\.name)).count > 1 && RoomSpokenDisplays.parts(all).count > 1 && !Self.has(all, "both|same")) {
            out.notice = RoomSpokenDisplays.onePicture
            out.text = ""
            out.said = []
        }
        return out
    }

    /// "My screen, on the Dell, has the chat."
    func deviceLine(_ said: [DeviceSaid], _ state: State) -> String? {
        guard let first = said.first else { return nil }
        let screens = (state.now.room.setup ?? RoomSetup()).myScreens
        let screen: RoomLiveScreen
        switch first.role {
        case .audience: screen = .audience
        case .mine(let id): screen = RoomSpokenDisplays.slot(id)
        case .nothing: return nil
        }
        let names = (state.screens[screen] ?? []).compactMap(\.known).map { role -> String in
            switch role {
            case .everyone: return "the gallery"
            case .talking: return "the speaker"
            case .screen: return first.role == .audience ? "your screen" : "the recording"
            case .list: return "the participants"
            case .question: return "questions"
            case .me: return "you"
            default: return "the " + role.title.lowercased()
            }
        }
        let title = RoomScreenRoles.title(first.role, in: screens)
        guard !names.isEmpty else { return "\(title) is on \(first.name)." }
        var list = RoomSetupRules.sentence(names)
        list = list.prefix(1).lowercased() + list.dropFirst()
        return "\(title), on \(first.name), has \(list.replacingOccurrences(of: " The ", with: " the "))."
    }

    // MARK: Names

    /// "Call it Chat screen", "name my second screen Notes": which screen, its name, and the words left.
    func rename(_ sentence: String, original: String, lastScreens: [RoomLiveScreen], _ room: SavedRoom)
        -> (id: String, name: String, rest: String)? {
        let pattern = "(?i)\\b(?:call|name|rename) (it|that|this|that one|this one|(?:my |the )?(?:(?:second|third|fourth|private|other) )?(?:screen|monitor|display))(?: to)?(?: the)? +([^,.;!?]+)"
        guard let whole = sentence.range(of: pattern, options: .regularExpression),
              let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: sentence, range: NSRange(whole, in: sentence)),
              let targetRange = Range(match.range(at: 1), in: sentence), let nameRange = Range(match.range(at: 2), in: sentence)
        else { return nil }
        let target = Self.padded(String(sentence[targetRange]))
        var name = String(sentence[nameRange]).trimmingCharacters(in: .whitespaces)
        let mine = (room.setup ?? RoomSetup()).myScreens
        let id: String
        if Self.has(target, "it|that|this|that one|this one") {
            // The room is what "call it" names, unless the name says it is a screen.
            guard Self.has(Self.padded(name), "screen|monitor|display"), let last = lastScreens.first,
                  let found = RoomSpokenDisplays.id(last) else { return nil }
            id = found
        } else {
            var at = Self.has(target, "second|other") ? 1 : Self.has(target, "third") ? 2 : Self.has(target, "fourth") ? 3 : 0
            // "My second screen" before there is one of yours means My screen.
            if at == 1 && mine.count == 1 && !Self.wantsMine(room.setup ?? RoomSetup()) { at = 0 }
            guard at < mine.count else { return nil }
            id = mine[at].id
        }
        name = original.range(of: name, options: .caseInsensitive).map { String(original[$0]) } ?? name
        name = name.prefix(1).uppercased() + name.dropFirst()
        var rest = sentence
        rest.removeSubrange(whole)
        return (id, name, rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,;.")))
    }

    /// What an assistant is told: your screens by their place, never a device\u{2019}s name.
    func forAssistant(_ words: String, over state: State) -> String {
        var changed = false
        let out = Self.sentences(words).map { sentence -> String in
            var text = RoomSpokenPicture.repaired(sentence)
            let was = text
            if let renamed = rename(text, original: sentence, lastScreens: state.lastScreens, state.now.room) { text = renamed.rest }
            text = asRoles(text, original: sentence, state.now.room).text
            // "A second" or "another screen" before there is one of yours means My screen, to the words and so to a model.
            let none = !Self.wantsMine(state.now.room.setup ?? RoomSetup())
            if none || state.now.secondIsFirst && (state.now.room.setup?.myScreens.count ?? 1) < 2 {
                if !Self.has(Self.padded(text), "my (private )?(screen|monitor|display)") {
                    let words = none ? "second|other|another" : "second"
                    text = text.replacingOccurrences(of: "\\b((a|my|the) )?(\(words)) (private )?(screen|monitor|display)\\b",
                                                     with: "my private screen", options: .regularExpression)
                }
            }
            if text != was { changed = true }
            return text
        }
        return changed ? out.filter { !$0.isEmpty }.joined(separator: ". ") : words
    }
}
