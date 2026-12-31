//
//  RoomSpokenDraft+Sure.swift
//  Greenroom Rooms
//
//  How sure the words are, while they are being said and once they are: what the next word could turn round is not
//  acted on, and what is said too plainly to be read two ways does not wait for an assistant. Pure.
//

import CoreGraphics
import Foundation

extension RoomSpokenDraft {
    /// Words that the next one can turn the other way: "questions can stay \u{2026} off", "I want no \u{2026}".
    private static let turners: Set = ["no", "not", "dont", "never", "without", "stay", "stays", "keep", "kept", "remain", "can", "be", "should"]

    /// What of the words still being heard may be acted on: all but an end of the last clause that is not decided yet.
    static func firm(_ partial: String) -> String {
        let marks = "(?i)[,.;!?]| and "
        var start = partial.startIndex
        while let found = partial.range(of: marks, options: .regularExpression, range: start..<partial.endIndex) { start = found.upperBound }
        let before = String(partial[..<start])
        var clause = partial[start...].split(separator: " ").map(String.init)
        let said = RoomNudgeWords.words(clause.joined(separator: " "))
        // A name is only a name once it is all said.
        if said.contains(where: { ["call", "name", "rename"].contains($0) }) { return before }
        // "Questions" alone is not yet on or off.
        if said.count <= 2, said.last == "question" || said.last == "questions" { return before }
        guard let last = said.last, turners.contains(last) else { return partial }
        let parts = RoomNudgeWords.parts(" " + said.joined(separator: " ") + " ")
        // A switch goes as a whole; beside a part, only the words that hang.
        if parts.allSatisfy({ $0 == .question }) { return before }
        while let word = clause.last, turners.contains(RoomNudgeWords.words(word).joined()) { clause.removeLast() }
        return before + clause.joined(separator: " ")
    }

    /// "Five people can join from elsewhere": about who may come, and nothing on a picture.
    static func onlyJoins(_ words: String) -> Bool {
        let text = " " + RoomNudgeWords.words(words).joined(separator: " ") + " "
        guard [" join ", " joins ", " joining ", " dial in ", " attend "].contains(where: text.contains) else { return false }
        return !RoomNudgeWords.screenNames.contains { text.contains(" \($0.0) ") }
            && !["left", "right", "corner", "top", "bottom", "middle", "link", "code"].contains { text.contains(" \($0) ") }
    }

    /// The parts a saying places on one screen, where it can only be read one way: one screen named, every part but
    /// the shared screen given its side, and nothing that compares, takes away or changes. Nil otherwise.
    static func plainParts(_ sentence: String) -> (screen: RoomLiveScreen, roles: Set<RoomLayoutRole>)? {
        let words = RoomSpokenPicture.repaired(sentence)
        func padded(_ text: String) -> String { " " + RoomNudgeWords.words(text).joined(separator: " ") + " " }
        let all = padded(words)
        let turned = ["no", "not", "dont", "without", "but", "except", "same", "instead", "like", "rest", "other", "swap",
                      "switch", "copy", "bigger", "smaller", "move", "if", "or", "only", "also", "too"]
        guard !turned.contains(where: { all.contains(" \($0) ") }) else { return nil }
        let screens = Set(RoomNudgeWords.screenNames.filter { $0.1.pictured && all.contains(" \($0.0) ") }.map(\.1))
        guard screens.count == 1, let screen = screens.first else { return nil }
        var roles: Set<RoomLayoutRole> = []
        for clause in words.replacingOccurrences(of: " and ", with: ",").split(whereSeparator: { ",.;".contains($0) }) {
            let text = padded(String(clause))
            let parts = RoomNudgeWords.parts(text)
            let sided = ["left", "right", "top", "bottom", "corner", "middle"].contains { text.contains(" \($0) ") }
            guard sided || parts.allSatisfy({ $0 == .screen }) else { return nil }
            roles.formUnion(parts)
        }
        return roles.isEmpty ? nil : (screen, roles)
    }

    /// Places a plain saying\u{2019}s parts at once, if the words did make all of them; what an assistant may then not move.
    mutating func trust(_ sentence: String, number: Int) -> Set<RoomLiveSpot> {
        guard let plain = Self.plainParts(sentence) else { return [] }
        certain.insert(number)
        var alone = self
        alone.partial = ""
        let there = Set((alone.state().screens[plain.screen] ?? []).compactMap(\.known))
        guard plain.roles.isSubset(of: there) else {
            certain.remove(number)
            return []
        }
        return Set(plain.roles.map { RoomLiveSpot(screen: plain.screen, role: $0) })
    }

    /// "Put the participants on the audience screen": the list of names, which the word lists would read as faces.
    static func listsTheHall(_ sentence: String, _ lastScreens: [RoomLiveScreen]) -> Bool {
        let text = " " + RoomNudgeWords.words(sentence).joined(separator: " ") + " "
        guard has(text, "participants|participant list|participants list|list of names|list of people"),
              !has(text, RoomWordRules.participantsActing)
        else { return false }
        let named = RoomNudgeWords.screenNames.filter { text.contains(" \($0.0) ") }.map(\.1)
        return named.contains(.audience) || named.isEmpty && lastScreens.first == .audience
    }

    // MARK: What a sentence asks

    static func plainly(_ sentence: String) -> String {
        var words = sentence.split(separator: " ").map(String.init)
        while let first = words.first?.lowercased(), ["and", "so", "um", "uh", "ok", "okay", "also"].contains(first) { words.removeFirst() }
        let text = words.prefix(12).joined(separator: " ")
        return words.count > 12 ? text + "\u{2026}" : text
    }

    /// Something was asked for: not a remark, a reason or "that's it".
    static func isWish(_ sentence: String) -> Bool {
        let words = RoomNudgeWords.words(sentence)
        guard words.count >= 3 else { return false }
        let text = " " + words.joined(separator: " ") + " "
        if ["i think thats", "thats what i want", "thats it", "thats all", "im done"].contains(where: { text.contains(" \($0) ") }) { return false }
        return ["want", "put", "show", "make", "add", "need", "use", "give", "set", "can you", "could you", "let", "move", "should", "please",
                "the thing", "left", "right", "corner", "change", "remove"].contains { text.contains(" \($0) ") }
    }

    static func answer(_ piece: String, _ question: RoomNudgeQuestion) -> RoomNudgeQuestion.Option? {
        let text = " " + RoomNudgeWords.words(piece).joined(separator: " ") + " "
        guard text.split(separator: " ").count <= 7 else { return nil }
        let found = question.options.filter { option in
            let title = option.title.lowercased()
            let audience = RoomNudgeWords.screenNames.filter { $0.1 == .audience }.map(\.0)
            let telling = title == "audience screen" ? audience : title == "recording" ? ["recording"]
                : title == "you" ? ["you", "me", "my face", "camera"] : [title, title.replacingOccurrences(of: "your ", with: "")]
            return (telling + RoomSpokenDisplays.tokens(title)).contains { text.contains(" \($0) ") }
        }
        if text.contains(" both ") {
            return .init(title: "Both", commands: question.options.flatMap(\.commands))
        }
        return found.count == 1 ? found[0] : nil
    }

    // MARK: As drawn

    /// One part of words alone on a screen of yours is as wide as a display gives it (`SecondDisplayLayout`), not as
    /// narrow as the ready-made picture of it. A layout of your own is drawn as it is.
    static func asDrawn(_ screens: [RoomLiveScreen: [RoomLayoutPart]], _ setup: RoomSetup?) -> [RoomLiveScreen: [RoomLayoutPart]] {
        var out = screens
        for (screen, parts) in screens where screen.isDisplay && parts.count == 1 {
            guard let mine = (setup ?? RoomSetup()).myScreens.first(where: { RoomSpokenDisplays.slot($0.id) == screen }),
                  mine.own == nil, let piece = parts[0].known.flatMap(RoomMineLayouts.piece),
                  [.chat, .questions, .list].contains(piece) else { continue }
            let size = CGSize(width: 1440, height: 900)
            guard let place = SecondDisplayLayout.arrange([piece], in: size).places[piece] else { continue }
            var part = parts[0]
            part.rect = UnitRect(x: place.minX / size.width, y: parts[0].rect.y, w: place.width / size.width, h: parts[0].rect.h)
            out[screen] = [part]
        }
        return out
    }

    // MARK: Names

    /// The words are read in small letters; a name is given as it was written.
    func asSpoken(_ run: inout Run) {
        let said = text + " " + partial
        func written(_ name: String) -> String {
            guard name == name.lowercased() else { return name }
            return said.range(of: name, options: .caseInsensitive).map { String(said[$0]) } ?? name
        }
        run.state.now.room.name = written(run.state.now.room.name)
        run.applied = run.applied.map { if case .name(let name) = $0 { return .name(written(name)) } else { return $0 } }
    }

    // MARK: Said of a screen

    /// A part\u{2019}s name on that screen, among its parts. A screen of yours and the audience screen\u{2019}s own parts hold
    /// the list of questions; a layout, the recording\u{2019}s or one of your own, holds the one that is put up.
    static func partTitle(_ role: RoomLayoutRole, on screen: RoomLiveScreen, among parts: [RoomLayoutPart]) -> String {
        if screen.isDisplay { return RoomMineLayouts.title(role) }
        let one = screen == .recording || parts.contains { !$0.id.hasPrefix("audience.") }
        return role == .question && one ? "Question" : RoomNudgeWords.partName(role)
    }

    /// "Your screen, chat and you".
    static func caption(_ screen: RoomLiveScreen, parts: [RoomLayoutPart], all: [RoomLiveScreen: [RoomLayoutPart]]) -> String {
        if screen == .laptop { return all[.audience] == nil ? "For their slides" : "The audience screen goes on it" }
        // Said in one order, however they lie.
        if screen.isDisplay {
            let names = parts.compactMap(\.known).map(RoomMineLayouts.title)
            return names.isEmpty ? "Only you see this" : RoomSetupRules.sentence(names)
        }
        let order: [RoomLayoutRole] = [.screen, .second, .talking, .next, .everyone, .list, .chat, .question, .code, .picture, .me]
        let roles = parts.compactMap(\.known).sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
        guard !roles.isEmpty else {
            switch screen {
            case .recording: return RoomRecordingViewRules.same
            case .audience: return "Say what goes on it"
            default: return "Only you see this"
            }
        }
        var words = RoomSetupRules.sentence(roles.map { partTitle($0, on: screen, among: parts) })
        if screen == .audience, !roles.contains(.me), all[.recording]?.contains(where: { $0.known == .me }) == true {
            words += ". Not you."
        }
        return words
    }
}
