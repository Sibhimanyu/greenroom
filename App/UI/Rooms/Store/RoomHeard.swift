//
//  RoomHeard.swift
//  Greenroom Rooms
//
//  What was heard in a person\u{2019}s sentence, flat and small (a word list or the on-device model fills it), and how it
//  becomes `RoomChange`s. Names of devices, pictures and layouts are matched here against what is really there, and
//  everything passes `RoomChangeRules`. Nothing said stays unsaid. Pure.
//

import Foundation

struct RoomHeard: Codable, Equatable {
    /// One setting said. The value is a word from a closed list ("on", "off", "blur", "justMe"), a number, or for a
    /// device, a layout or a name, the words used for it.
    enum Setting: String, Codable, CaseIterable {
        case rename, camera, secondCamera, callSees, microphone, alsoRecord, background, countdown
        case audienceScreen, mySecondScreen, swapScreens
        case audienceRoom, audienceRecording, audienceSharedScreen, audiencePicture, audiencePeople, audienceChat,
             audienceQuestions, audienceCode
        case secondEveryone, secondRecording, secondQuestions, secondChat
        case separateRecording, recordingShows, includeMe, deleteLayout
        case questions, guests, webControl, recordOnOpen, shareOnOpen, presenterLaptop, personalLink, keepsLastFive, autoAdmit, saysRunsOn
        /// "Participants see": "on" is One picture; the layout is "recording" or a ready-made one\u{2019}s word.
        case onePicture, pictureLayout
    }

    struct Item: Codable, Equatable {
        var setting: Setting
        var value: String
    }

    var items: [Item] = []
    /// A recording layout described: who is where.
    var layout: [RoomLayoutWish.Part] = []
    /// A name the room could have, from what it is for. Only a suggestion.
    var suggestedName: String? = nil
    /// What was asked for that no setting does.
    var unplaced: [String] = []
    /// What was said about a picture that nothing could be made of (`RoomPartsRules`).
    var unreadRecording: String? = nil
    var unreadAudience: String? = nil

    subscript(_ setting: Setting) -> String? { items.first { $0.setting == setting }?.value }

    /// The first saying of a setting stands.
    mutating func add(_ setting: Setting, _ value: String) {
        if self[setting] == nil { items.append(Item(setting: setting, value: value)) }
    }
}

struct RoomUnderstood: Equatable {
    var changes: [RoomChange] = []
    var said: Set<RoomChange.Kind> = []
    var roomName: String? = nil
    /// What could not be placed or done, in plain words.
    var unplaced: [String] = []
    var unreadRecording: String? = nil
    var unreadAudience: String? = nil
}

enum RoomMeaning {
    static func understand(_ heard: RoomHeard, _ room: SavedRoom, _ facts: RoomChangeFacts) -> RoomUnderstood {
        var out = RoomUnderstood(roomName: heard.suggestedName, unplaced: heard.unplaced,
                                 unreadRecording: heard.unreadRecording, unreadAudience: heard.unreadAudience)
        var changes: [RoomChange] = []
        let setup = room.setup ?? RoomSetup()
        func say(_ change: RoomChange) { if !changes.contains(change) { changes.append(change) } }
        func miss(_ words: String) { if !out.unplaced.contains(words) { out.unplaced.append(words) } }

        for item in heard.items {
            let value = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
            let on: Bool? = value == "on" ? true : value == "off" ? false : nil
            /// An on or off setting; any other value says nothing.
            func flag(_ change: (Bool) -> RoomChange) { if let on { say(change(on)) } }
            func part(_ part: RoomAudiencePart) { flag { .audiencePart(part, on: $0) } }
            func piece(_ piece: SecondPiece) { flag { .secondPiece(piece, on: $0) } }

            switch item.setting {
            case .rename: if !value.isEmpty { say(.name(value)) }
            case .camera:
                if value == "same" { say(.camera(nil)) } else if value == "mac" { say(.camera("")) }
                else if let found = device(value, facts.cameras) { say(.camera(found)) }
                else { miss("There is no camera called \u{201C}\(value)\u{201D}") }
            case .secondCamera:
                let others = facts.cameras.filter { $0.id != facts.firstCamera }
                if value == "off" { say(.secondCamera(nil)) }
                else if value == "on", others.count == 1 { say(.secondCamera(others[0].id)) }
                else if let found = device(value, others) { say(.secondCamera(found)) }
                else { miss("Which camera should be the second one?") }
            case .callSees:
                if let call = RoomCallCameras(rawValue: value) { say(.callCameras(call)) }
            case .microphone:
                if value == "same" { say(.microphone(nil)) } else if value == "mac" { say(.microphone("")) }
                else if let found = device(value, facts.mics) { say(.microphone(found)) }
                else { miss("There is no microphone called \u{201C}\(value)\u{201D}") }
            case .alsoRecord:
                if let found = device(value, facts.alsoMics) { say(.alsoRecord(mic: found, on: true)) }
                else { miss("There is no microphone called \u{201C}\(value)\u{201D}") }
            case .background:
                if value == "picture", let first = facts.pictures.first { say(.background(RoomPictureRules.key(first.id))) }
                else if value == "normal" || value == "blur" || value == "own" || CameraBackgroundPreset(rawValue: value) != nil {
                    say(.background(value))
                }
            case .countdown: if let seconds = Int(value) { say(.countdown(seconds)) }
            case .audienceScreen: flag { .screenUse(.audience, on: $0) }
            case .mySecondScreen: flag { .screenUse(.people, on: $0) }
            case .swapScreens: if on != false { say(.swapScreens) }
            case .audienceRoom: part(.room)
            case .audienceRecording: part(.recording)
            case .audienceSharedScreen: part(.sharedScreen)
            case .audiencePicture: part(.picture)
            case .audiencePeople: part(.people)
            case .audienceChat: part(.chat)
            case .audienceQuestions: part(.questions)
            case .audienceCode: part(.code)
            case .secondEveryone: piece(.everyone)
            case .secondRecording: piece(.recording)
            case .secondQuestions: piece(.questions)
            case .secondChat: piece(.chat)
            case .separateRecording: flag(RoomChange.separateRecording)
            case .recordingShows:
                if value == "sameAsMyView" { say(.separateRecording(false)) }
                else if let own = setup.ownLayouts.first(where: { plain(value).contains(plain($0.name)) }) {
                    say(.recordingLayout(.own(own.id)))
                } else {
                    let mode = RoomRecordingMode(kept: value)
                    if mode.kept == value { say(.recordingLayout(mode)) }
                }
            case .includeMe: flag(RoomChange.includeMe)
            case .deleteLayout:
                if let own = setup.ownLayouts.first(where: { plain(value).contains(plain($0.name)) }) { say(.deleteLayout(own.id)) }
                else { miss("There is no layout called \u{201C}\(value)\u{201D}") }
            case .questions: flag(RoomChange.questions)
            case .guests: flag(RoomChange.guests)
            case .webControl: flag(RoomChange.webControl)
            case .recordOnOpen: flag(RoomChange.recordOnOpen)
            case .keepsLastFive: flag(RoomChange.keepsLastFive)
            case .autoAdmit: flag(RoomChange.autoAdmit)
            case .saysRunsOn: flag(RoomChange.saysRunsOn)
            case .onePicture: flag(RoomChange.onePicture)
            case .pictureLayout: say(.pictureLayout(value == RoomPictureLayout.sameWord ? nil : value))
            case .shareOnOpen: flag(RoomChange.shareOnOpen)
            case .presenterLaptop: flag(RoomChange.presenterLaptop)
            case .personalLink: flag(RoomChange.personalLink)
            }
        }

        if !heard.layout.isEmpty {
            let id = "said"
            let wish = RoomLayoutWish(parts: settled(heard.layout))
            let name = RoomPartsRules.name(wish.parts)
            switch wish.layout(name: name, id: id) {
            case .failure(let why): miss(why.reason)
            case .success:
                changes.removeAll { if case .recordingLayout = $0 { return true }; return false }
                say(.makeLayout(name: name, wish: wish, id: id))
                say(.recordingLayout(.own(id)))
            }
        }
        complete(&changes)

        // The rules have the last word. What only needs a yes stays: asking for it is the screen\u{2019}s.
        var strict = facts
        strict.strict = true
        let result = RoomChangeRules.apply(changes, to: room, strict)
        for refusal in result.refused where refusal.question == nil {
            miss(refusal.reason)
            changes.removeAll { $0 == refusal.change }
        }
        out.changes = changes
        out.said = Set(changes.map(\.kind))
        return out
    }

    /// What a saying needs beside it: a part on a screen needs that screen, a layout needs a recording of its own.
    private static func complete(_ changes: inout [RoomChange]) {
        func has(_ test: (RoomChange) -> Bool) -> Bool { changes.contains(where: test) }
        if has({ if case .audiencePart(_, true) = $0 { return true }; return false }),
           !has({ if case .screenUse(.audience, _) = $0 { return true }; return false }) {
            changes.append(.screenUse(.audience, on: true))
        }
        if has({ if case .secondPiece(_, true) = $0 { return true }; return false }),
           !has({ if case .screenUse(.people, _) = $0 { return true }; return false }) {
            changes.append(.screenUse(.people, on: true))
        }
        if has({ if case .recordingLayout = $0 { return true }; return false }),
           !has({ if case .separateRecording = $0 { return true }; return false }) {
            changes.append(.separateRecording(true))
        }
    }

    /// Each who once, and no two in one place: the later of two gives way to "beside".
    private static func settled(_ parts: [RoomLayoutWish.Part]) -> [RoomLayoutWish.Part] {
        var seen: Set<RoomLayoutWish.Who> = [], taken: Set<RoomLayoutWish.Place> = []
        var out: [RoomLayoutWish.Part] = []
        for var part in parts where part.who != .picture && seen.insert(part.who).inserted {
            if !taken.insert(part.at).inserted {
                part.at = .beside
                if !taken.insert(.beside).inserted { continue }
            }
            if part.shape == .cutout && part.who != .me && part.who != .second { part.shape = nil }
            out.append(part)
        }
        // What fills the picture goes at the back.
        return out.filter { $0.at == .full } + out.filter { $0.at != .full }
    }

    private static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The one device these words name: by the whole name, else by the only one sharing a telling word.
    static func device(_ words: String, _ list: [RoomDeviceChoice]) -> String? {
        if let found = list.first(where: { $0.id == words || plain($0.name) == plain(words) }) { return found.id }
        let dull: Set<String> = ["camera", "cam", "microphone", "mic", "the", "my", "a", "pro", "hd", "macbook", "built", "in"]
        func split(_ text: String) -> [String] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        func matches(_ keep: (String) -> Bool) -> [RoomDeviceChoice] {
            let said = split(words).filter(keep)
            return list.filter { device in
                split(device.name).filter(keep).contains { name in
                    said.contains { $0 == name || ($0.count >= 3 && (name.hasPrefix($0) || $0.hasPrefix(name) && name.count >= 3)) }
                }
            }
        }
        let telling = matches { !dull.contains($0) }
        if telling.count == 1 { return telling[0].id }
        // "The MacBook\u{2019}s", "the built in one".
        let loose = matches { !["camera", "cam", "microphone", "mic", "the", "my", "a"].contains($0) }
        return loose.count == 1 ? loose[0].id : nil
    }
}
