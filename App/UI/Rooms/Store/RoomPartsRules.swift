//
//  RoomPartsRules.swift
//  Greenroom Rooms
//
//  The parts `RoomPartsRead` found, made into what was heard: a ready-made recording layout where one matches, else
//  one of those parts, named for them; exactly those parts on the audience screen. Where it speaks for a picture it
//  stands over the word lists and the model, which read one clause at a time and lose a correction or a "same as".
//  Also how a combination is said on the card. Pure.
//

import Foundation

enum RoomPartsRules {
    typealias Part = RoomPartsRead.Part

    /// "Screen + chat + you": one order, however they were listed.
    static func combination(_ names: [String]) -> String {
        let joined = names.joined(separator: " + ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    static func name(_ parts: [RoomLayoutWish.Part]) -> String {
        let order: [RoomLayoutWish.Who] = [.screen, .second, .person1, .person2, .everyone, .chat, .question, .picture, .me]
        let words: [RoomLayoutWish.Who: String] = [.screen: "screen", .second: "second camera", .person1: "speaker",
            .person2: "second speaker", .everyone: "people", .chat: "chat", .question: "questions", .picture: "picture", .me: "you"]
        return combination(order.filter { who in parts.contains { $0.who == who } }.compactMap { words[$0] })
    }

    /// The audience screen\u{2019}s line: "Screen + chat". Never the room beside something named. Nil: one thing, or an
    /// arrangement with a name of its own, said as Room settings says it.
    static func audienceWords(_ setup: RoomSetup) -> String? {
        guard setup.uses?.audience == true, setup.audience.pick == nil else { return nil }
        switch setup.audience.layout {
        case .auto, .own: return nil
        default: break
        }
        let words: [RoomAudiencePart: String] = [.sharedScreen: "screen", .recording: "the recording", .people: "people",
            .chat: "chat", .questions: "questions", .code: "code", .picture: "picture"]
        let order: [RoomAudiencePart] = [.sharedScreen, .recording, .people, .chat, .questions, .code, .picture]
        let wanted = RoomSetupRules.wanted(setup)
        let said = order.filter(wanted.contains).compactMap { words[$0] }
        return said.count > 1 ? combination(said) : nil
    }

    // MARK: Over what else was heard

    /// `heard` with what the parts say put over it. `guessed` gets what only follows.
    static func apply(_ text: String, to heard: inout RoomHeard, guessed: inout RoomHeard) {
        let read = RoomPartsRead.read(text)
        audience(read, &heard, &guessed)
        recording(read, text, &heard, &guessed)
        switches(read, text, &heard, &guessed)
        unread(read, &heard, guessed)
    }

    static func apply(_ text: String, to heard: inout RoomHeard) {
        var guessed = RoomHeard()
        apply(text, to: &heard, guessed: &guessed)
        for item in guessed.items { heard.add(item.setting, item.value) }
    }

    private static let audienceSettings: [(Part, RoomHeard.Setting)] = [
        (.screen, .audienceSharedScreen), (.chat, .audienceChat), (.question, .audienceQuestions), (.code, .audienceCode),
        (.picture, .audiencePicture), (.me, .audiencePeople), (.everyone, .audiencePeople), (.talking, .audiencePeople),
    ]

    private static func drop(_ settings: Set<RoomHeard.Setting>, _ heard: inout RoomHeard, _ guessed: inout RoomHeard) {
        heard.items.removeAll { settings.contains($0.setting) }
        guessed.items.removeAll { settings.contains($0.setting) }
    }

    private static func put(_ setting: RoomHeard.Setting, _ value: String, _ heard: inout RoomHeard) {
        heard.items.removeAll { $0.setting == setting }
        heard.add(setting, value)
    }

    private static func audience(_ read: RoomPartsRead, _ heard: inout RoomHeard, _ guessed: inout RoomHeard) {
        let all = Set(audienceSettings.map(\.1)).union([.audienceRoom, .audienceRecording])
        let spec = read.specs[.audience] ?? .init()
        let parts = read.parts(.audience)
        if read.emptied.contains(.audience), spec.empty {
            drop(all.union([.audienceScreen]), &heard, &guessed)
            return
        }
        // "The recording on the projector", with nothing of the recording\u{2019}s own to copy.
        guard !parts.isEmpty || !spec.removed.isEmpty else { return }
        let exact = spec.exact || parts.count > 1
        // What only follows gives way to what was listed.
        guessed.items.removeAll { all.contains($0.setting) }
        if exact { drop(all, &heard, &guessed) } else { drop([.audienceRoom], &heard, &guessed) }
        for part in parts.sorted() {
            if let setting = audienceSettings.first(where: { $0.0 == part })?.1 { put(setting, "on", &heard) }
        }
        // "The room" goes once parts are named; in an exact list, so does everything not in it.
        put(.audienceRoom, "off", &heard)
        if exact {
            for (part, setting) in audienceSettings where !parts.contains(part) && heard[setting] == nil {
                if heard.items.contains(where: { $0.setting == setting }) { continue }
                put(setting, "off", &heard)
            }
        }
        put(.audienceScreen, "on", &heard)
    }

    private static let recordingSettings: Set<RoomHeard.Setting> = [.separateRecording, .recordingShows, .includeMe]

    private static func ready(_ parts: Set<Part>) -> String? {
        switch parts {
        case [.screen]: return "screenOnly"
        case [.me]: return "justMe"
        case [.talking]: return "activeSpeaker"
        case [.everyone]: return "everyone"
        case [.screen, .talking]: return "screenAndSpeaker"
        case [.screen, .me]: return "screenAndMe"
        default: return nil
        }
    }

    private static func recording(_ read: RoomPartsRead, _ text: String, _ heard: inout RoomHeard, _ guessed: inout RoomHeard) {
        let spec = read.specs[.recording] ?? .init()
        // A code to ask is not recorded.
        let parts = read.parts(.recording).subtracting([.code, .picture])
        let others = heard[.recordingShows] ?? guessed[.recordingShows]
        if parts.isEmpty {
            if read.emptied.contains(.recording) { drop(recordingSettings, &heard, &guessed); heard.layout = [] }
            return
        }
        // One thing named, and the lists have their own reading of it ("both of us side by side"): theirs stands.
        if parts.count == 1, !spec.exact, let others, others != "sameAsMyView", others != ready(parts) { return }
        drop(recordingSettings, &heard, &guessed)
        put(.separateRecording, "on", &heard)
        let placed = heard.layout.contains { $0.at != .beside && $0.at != .full }
        if placed {
            // Places said: theirs, with what else was listed put beside.
            let whos = Set(heard.layout.map(\.who))
            heard.layout += wish(parts, read.shape).filter { !whos.contains($0.who) }
        } else if let ready = ready(parts) {
            heard.layout = []
            put(.recordingShows, ready, &heard)
        } else {
            heard.layout = wish(parts, read.shape)
        }
    }

    /// The main thing large, words in a column beside it, the cameras small over it.
    static func wish(_ parts: Set<Part>, _ shape: RoomLayoutWish.Shape?) -> [RoomLayoutWish.Part] {
        typealias Piece = RoomLayoutWish.Part
        var out: [Piece] = []
        let words: [(Part, RoomLayoutWish.Who)] = [(.chat, .chat), (.question, .question)]
        let column = words.filter { parts.contains($0.0) }
        let pictures: [(Part, RoomLayoutWish.Who)] = [(.screen, .screen), (.everyone, .everyone), (.talking, .person1),
                                                     (.second, .second), (.me, .me)]
        let shown = pictures.filter { parts.contains($0.0) }
        let main = shown.first?.1
        if let main { out.append(Piece(who: main, at: column.isEmpty ? .full : .beside)) }
        for (i, piece) in column.enumerated() {
            if main == nil && column.count == 1 { out.append(Piece(who: piece.1, at: .full)) }
            else { out.append(Piece(who: piece.1, at: i == 0 ? .right : .bottom, size: .small)) }
        }
        // Over the main thing: with a column at the right, at the left.
        var corners: [RoomLayoutWish.Place] = column.isEmpty ? [.bottomRight, .bottomLeft, .topRight] : [.bottomLeft, .topLeft, .topRight]
        for piece in shown.dropFirst().reversed() {
            let own = piece.1 == .me || piece.1 == .second
            out.append(Piece(who: piece.1, at: corners.removeFirst(), size: .small, shape: own ? shape : nil))
            if corners.isEmpty { break }
        }
        return out
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: " (\(pattern)) ", options: .regularExpression) != nil
    }

    private static func switches(_ read: RoomPartsRead, _ text: String, _ heard: inout RoomHeard, _ guessed: inout RoomHeard) {
        let words = " " + RoomWordRules.words(text).joined(separator: " ") + " "
        // "Questions can stay off" is the room\u{2019}s switch, whatever picture was last spoken of.
        if matches(words, "questions? (can |should |will |may )?(stay|stays|remain|remains|be kept|kept) off|keep (the )?questions off|leave (the )?questions off") {
            drop([.audienceQuestions, .secondQuestions], &heard, &guessed)
            put(.questions, "off", &heard)
        }
        if text.range(of: "(^|[.!?,;]\\s*)(and |so )?(no questions( please)?)\\s*($|[.!?,;])", options: [.regularExpression, .caseInsensitive]) != nil {
            drop([.audienceQuestions, .secondQuestions], &heard, &guessed)
            put(.questions, "off", &heard)
        }
        if matches(words, "let (them|people|students|everyone) ask( me)?( their)? questions|questions (are )?on") {
            drop([.audienceQuestions, .secondQuestions], &heard, &guessed)
            put(.questions, "on", &heard)
        }
        // A projector nobody spoke of stays as it is.
        if read.specs[.recording] != nil, !read.named.contains(.audience) {
            drop(Set(audienceSettings.map(\.1)).union([.audienceRoom, .audienceRecording]), &heard, &guessed)
        }
        // "Mirrors what\u{2019}s in the room" is a setting of its own.
        if read.parts(.audience).isEmpty, read.named.contains(.audience),
           matches(words, "(mirrors|matches|same as|shows) (what(s| is) in |what )?(the |my )?room( view| sees)?") {
            put(.audienceRoom, "on", &heard)
        }
        if read.named.contains(.recording), matches(words, "(match|matches|same as|exactly) (my |my own )view|(match|matches) what i see") {
            drop(recordingSettings, &heard, &guessed)
            put(.recordingShows, "sameAsMyView", &heard)
        }
        if matches(words, "(dont|not|never) (want to )?(be )?(share|sharing) (my |the )?screen|(not|wont) (be )?screen ?sharing|nothing (gets |is )?shared?|dont start by (showing|sharing)"),
           !matches(words, "when (the |it |i )?(room )?opens") {
            put(.shareOnOpen, "off", &heard)
        }
        let showsScreen = read.parts(.audience).contains(.screen) || read.parts(.recording).contains(.screen)
        let sharing = "screen ?share|screen sharing|share my screen|sharing my screen|shared? screen|ill be sharing"
        if showsScreen, heard[.shareOnOpen] == nil, matches(words, sharing),
           !matches(words, "(no|not|dont|without|never) (\\w+ )?(screen ?share|screen sharing|share my screen|sharing my screen)") {
            put(.shareOnOpen, "on", &heard)
        }
    }

    /// A picture was spoken of and nothing was made of it: its question is asked, never answered for them.
    private static func unread(_ read: RoomPartsRead, _ heard: inout RoomHeard, _ guessed: RoomHeard) {
        func has(_ test: (RoomHeard.Setting) -> Bool) -> Bool { (heard.items + guessed.items).contains { test($0.setting) } }
        // "Same as my view" only for somebody who said so.
        if let said = read.spoken[.recording], heard.layout.isEmpty, !has({ recordingSettings.contains($0) || $0 == .recordOnOpen || $0 == .audienceRecording }) {
            heard.unreadRecording = said
        }
        if let said = read.spoken[.audience], !has({ $0.rawValue.hasPrefix("audience") || $0 == .presenterLaptop }) {
            heard.unreadAudience = said
        }
    }

    /// Whether these words ask for the recording to be what they see.
    static func asksForView(_ text: String) -> Bool {
        matches(" " + RoomWordRules.words(text).joined(separator: " ") + " ",
                "my view|my own view|what i see|what i am seeing|what im seeing|my own screen|same as me|same as mine|exactly what (i|my)( \\w+)? (see|sees|view)|as i see it|the room view|same as the room")
    }
}
