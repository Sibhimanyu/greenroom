//
//  RoomChange.swift
//  Greenroom Rooms
//
//  One thing a person can set in a room, as a value (plans/rooms/briefs/night-3-room-changes.md): a press, a chat or
//  a page says the same. Saved by stable names; one that is unknown or damaged is refused with a reason, never
//  guessed. What it does is `RoomChangeRules`; only `RoomChanger` does it. Never here: recording, sharing, closing or
//  deleting a room, letting in, removing or inviting people, signing in. Foundation only.
//

import Foundation

enum RoomChange: Equatable {
    case name(String)
    /// nil is "Same as in Settings", "" is "Same as the Mac".
    case camera(String?)
    /// nil is Off.
    case secondCamera(String?)
    case callCameras(RoomCallCameras)
    case microphone(String?)
    case speaker(String?)
    /// Who may share in the call: only you, or everyone.
    case onlyYouShare(Bool)
    case alsoRecord(mic: String, on: Bool)
    /// "normal", "blur", "own" (this Mac\u{2019}s picture), a built-in picture\u{2019}s name or a room picture\u{2019}s key.
    case background(String)
    /// The room\u{2019}s picture: one of the ten by name, or one of its own (`RoomArtRules.key`).
    case picture(String)
    case countdown(Int)
    case audiencePart(RoomAudiencePart, on: Bool)
    case audiencePicture(String)
    /// A layout tile of the audience screen; `.recording` follows what is recorded.
    case audienceLayout(RoomAudienceLayout)
    case secondPiece(SecondPiece, on: Bool)
    case screenUse(ScreenUse, on: Bool)
    case swapScreens
    /// A screen told "Not now" may be used again.
    case askAboutScreen(String)
    /// What one display shows in this room, kept with the display itself.
    case display(ScreenIdentity, DisplayShow)
    /// The room\u{2019}s own layout for a private display not met yet.
    case mineLayout(String)
    /// Your screens as they are to be: named, laid out, added, removed (`RoomScreenRoles.apply`).
    case myScreens([RoomMyScreen])
    /// Which screen one display is.
    case displayRole(ScreenIdentity, RoomScreenRole)
    case separateRecording(Bool)
    case recordingLayout(RoomRecordingMode)
    case includeMe(Bool)
    case saveLayout(RoomOwnLayout)
    case makeLayout(name: String, wish: RoomLayoutWish, id: String)
    case renameLayout(id: String, name: String)
    case duplicateLayout(id: String, as: String)
    case deleteLayout(String)
    case questions(Bool)
    case guests(Bool)
    case webControl(Bool)
    case recordOnOpen(Bool)
    case keepsLastFive(Bool)
    case autoAdmit(Bool)
    case saysRunsOn(Bool)
    case shareOnOpen(Bool)
    case presenterLaptop(Bool)
    case personalLink(Bool)
    /// Emoji rising over the audience screen, and over the recording.
    case audienceReactions(Bool)
    case recordingReactions(Bool)
    case shownReactions(RoomShownReactions)
    /// "Participants see": One picture, or Screen and camera; and One picture\u{2019}s layout (nil: the recording\u{2019}s).
    case onePicture(Bool)
    case pictureLayout(String?)

    /// The stable names.
    enum Kind: String, CaseIterable {
        case name, camera, secondCamera, callCameras, microphone, speaker, onlyYouShare, alsoRecord, background, countdown, audiencePart,
             audiencePicture, audienceLayout, secondPiece, screenUse, swapScreens, askAboutScreen, separateRecording, recordingLayout,
             includeMe, saveLayout, makeLayout, renameLayout, duplicateLayout, deleteLayout, questions, guests,
             webControl, recordOnOpen, keepsLastFive, autoAdmit, saysRunsOn, shareOnOpen, presenterLaptop, personalLink, display, mineLayout, myScreens, displayRole,
             audienceReactions, recordingReactions, shownReactions, onePicture, pictureLayout, picture
    }

    var kind: Kind {
        switch self {
        case .name: return .name
        case .camera: return .camera
        case .secondCamera: return .secondCamera
        case .callCameras: return .callCameras
        case .microphone: return .microphone
        case .speaker: return .speaker
        case .onlyYouShare: return .onlyYouShare
        case .alsoRecord: return .alsoRecord
        case .background: return .background
        case .picture: return .picture
        case .countdown: return .countdown
        case .audiencePart: return .audiencePart
        case .audiencePicture: return .audiencePicture
        case .audienceLayout: return .audienceLayout
        case .secondPiece: return .secondPiece
        case .screenUse: return .screenUse
        case .swapScreens: return .swapScreens
        case .askAboutScreen: return .askAboutScreen
        case .display: return .display
        case .mineLayout: return .mineLayout
        case .myScreens: return .myScreens
        case .displayRole: return .displayRole
        case .separateRecording: return .separateRecording
        case .recordingLayout: return .recordingLayout
        case .includeMe: return .includeMe
        case .saveLayout: return .saveLayout
        case .makeLayout: return .makeLayout
        case .renameLayout: return .renameLayout
        case .duplicateLayout: return .duplicateLayout
        case .deleteLayout: return .deleteLayout
        case .questions: return .questions
        case .guests: return .guests
        case .webControl: return .webControl
        case .recordOnOpen: return .recordOnOpen
        case .keepsLastFive: return .keepsLastFive
        case .autoAdmit: return .autoAdmit
        case .saysRunsOn: return .saysRunsOn
        case .shareOnOpen: return .shareOnOpen
        case .presenterLaptop: return .presenterLaptop
        case .personalLink: return .personalLink
        case .audienceReactions: return .audienceReactions
        case .recordingReactions: return .recordingReactions
        case .shownReactions: return .shownReactions
        case .onePicture: return .onePicture
        case .pictureLayout: return .pictureLayout
        }
    }
}

/// Why what was read is not a change.
struct RoomChangeUnread: Error, Equatable {
    var reason: String
}

extension RoomChange: Codable {
    private enum Key: String, CodingKey { case change, to, on, mic, part, piece, use, picture, screen, layout, name, wish, id, copy, screens, role }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(kind.rawValue, forKey: .change)
        switch self {
        case .name(let name): try box.encode(name, forKey: .to)
        // Written as null, so that a missing value is not taken for "Same as in Settings" or Off.
        case .camera(let uid), .secondCamera(let uid), .microphone(let uid), .speaker(let uid): try box.encode(uid, forKey: .to)
        case .callCameras(let call): try box.encode(call.rawValue, forKey: .to)
        case .alsoRecord(let mic, let on): try box.encode(mic, forKey: .mic); try box.encode(on, forKey: .on)
        case .background(let choice), .picture(let choice): try box.encode(choice, forKey: .to)
        case .countdown(let seconds): try box.encode(seconds, forKey: .to)
        case .audiencePart(let part, let on): try box.encode(part.rawValue, forKey: .part); try box.encode(on, forKey: .on)
        case .audiencePicture(let picture): try box.encode(picture, forKey: .picture)
        case .audienceLayout(let layout): try box.encode(layout.word, forKey: .to)
        case .secondPiece(let piece, let on): try box.encode(piece.rawValue, forKey: .piece); try box.encode(on, forKey: .on)
        case .screenUse(let use, let on): try box.encode(use.rawValue, forKey: .use); try box.encode(on, forKey: .on)
        case .swapScreens: break
        case .display(let screen, let show): try box.encode(screen, forKey: .screen); try box.encode(show, forKey: .to)
        case .mineLayout(let id): try box.encode(id, forKey: .id)
        case .myScreens(let list): try box.encode(list, forKey: .screens)
        case .displayRole(let screen, let role): try box.encode(screen, forKey: .screen); try box.encode(role.word, forKey: .role)
        case .askAboutScreen(let screen): try box.encode(screen, forKey: .screen)
        case .recordingLayout(let mode): try box.encode(Self.word(mode), forKey: .to)
        case .saveLayout(let layout): try box.encode(layout, forKey: .layout)
        case .makeLayout(let name, let wish, let id):
            try box.encode(name, forKey: .name); try box.encode(wish, forKey: .wish); try box.encode(id, forKey: .id)
        case .renameLayout(let id, let name): try box.encode(id, forKey: .id); try box.encode(name, forKey: .name)
        case .duplicateLayout(let id, let copy): try box.encode(id, forKey: .id); try box.encode(copy, forKey: .copy)
        case .deleteLayout(let id): try box.encode(id, forKey: .id)
        case .separateRecording(let on), .includeMe(let on), .questions(let on), .guests(let on), .webControl(let on),
             .recordOnOpen(let on), .keepsLastFive(let on), .autoAdmit(let on), .saysRunsOn(let on), .shareOnOpen(let on), .presenterLaptop(let on), .personalLink(let on),
             .audienceReactions(let on), .recordingReactions(let on), .onePicture(let on), .onlyYouShare(let on):
            try box.encode(on, forKey: .on)
        case .shownReactions(let shown): try box.encode(shown, forKey: .to)
        case .pictureLayout(let word): try box.encode(word, forKey: .to)
        }
    }

    init(from decoder: Decoder) throws {
        guard let box = try? decoder.container(keyedBy: Key.self), let word = try? box.decode(String.self, forKey: .change)
        else { throw RoomChangeUnread(reason: "This is not a change to a room") }
        guard let kind = Kind(rawValue: word) else {
            throw RoomChangeUnread(reason: "There is no setting called \u{201C}\(word)\u{201D}")
        }
        let damaged = RoomChangeUnread(reason: "The change to \u{201C}\(word)\u{201D} is damaged")
        func get<T: Decodable>(_ key: Key) throws -> T {
            guard let value = try? box.decode(T.self, forKey: key) else { throw damaged }
            return value
        }
        func uid() throws -> String? {
            guard box.contains(.to) else { throw damaged }
            return (try? box.decodeNil(forKey: .to)) == true ? nil : try get(.to) as String
        }
        func known<T: RawRepresentable>(_ key: Key) throws -> T where T.RawValue == String {
            guard let value = T(rawValue: try get(key)) else { throw damaged }
            return value
        }
        switch kind {
        case .name: self = .name(try get(.to))
        case .camera: self = .camera(try uid())
        case .secondCamera: self = .secondCamera(try uid())
        case .microphone: self = .microphone(try uid())
        case .speaker: self = .speaker(try uid())
        case .onlyYouShare: self = .onlyYouShare(try get(.on))
        case .callCameras: self = .callCameras(try known(.to))
        case .alsoRecord: self = .alsoRecord(mic: try get(.mic), on: try get(.on))
        case .background: self = .background(try get(.to))
        case .picture: self = .picture(try get(.to))
        case .countdown: self = .countdown(try get(.to))
        case .audiencePart: self = .audiencePart(try known(.part), on: try get(.on))
        case .audiencePicture: self = .audiencePicture(try get(.picture))
        case .audienceLayout:
            guard let layout = RoomAudienceLayout(word: try get(.to)) else { throw damaged }
            self = .audienceLayout(layout)
        case .secondPiece: self = .secondPiece(try known(.piece), on: try get(.on))
        case .screenUse: self = .screenUse(try known(.use), on: try get(.on))
        case .swapScreens: self = .swapScreens
        case .display: self = .display(try get(.screen), try get(.to))
        case .mineLayout: self = .mineLayout(try get(.id))
        case .myScreens: self = .myScreens(try get(.screens))
        case .displayRole: self = .displayRole(try get(.screen), RoomScreenRole(word: try get(.role)))
        case .askAboutScreen: self = .askAboutScreen(try get(.screen))
        case .separateRecording: self = .separateRecording(try get(.on))
        case .recordingLayout:
            guard let mode = Self.mode(try get(.to)) else { throw damaged }
            self = .recordingLayout(mode)
        case .includeMe: self = .includeMe(try get(.on))
        case .saveLayout:
            // A layout read leniently would lose parts unsaid.
            struct Whole: Decodable { let name: String; let parts: [RoomLayoutPart] }
            guard (try? box.decode(Whole.self, forKey: .layout)) != nil else { throw damaged }
            self = .saveLayout(try get(.layout))
        case .makeLayout:
            let id: String? = box.contains(.id) ? try get(.id) : nil
            self = .makeLayout(name: try get(.name), wish: try get(.wish), id: id ?? UUID().uuidString)
        case .renameLayout: self = .renameLayout(id: try get(.id), name: try get(.name))
        case .duplicateLayout:
            let copy: String? = box.contains(.copy) ? try get(.copy) : nil
            self = .duplicateLayout(id: try get(.id), as: copy ?? UUID().uuidString)
        case .deleteLayout: self = .deleteLayout(try get(.id))
        case .questions: self = .questions(try get(.on))
        case .guests: self = .guests(try get(.on))
        case .webControl: self = .webControl(try get(.on))
        case .recordOnOpen: self = .recordOnOpen(try get(.on))
        case .keepsLastFive: self = .keepsLastFive(try get(.on))
        case .autoAdmit: self = .autoAdmit(try get(.on))
        case .saysRunsOn: self = .saysRunsOn(try get(.on))
        case .shareOnOpen: self = .shareOnOpen(try get(.on))
        case .presenterLaptop: self = .presenterLaptop(try get(.on))
        case .personalLink: self = .personalLink(try get(.on))
        case .audienceReactions: self = .audienceReactions(try get(.on))
        case .recordingReactions: self = .recordingReactions(try get(.on))
        case .shownReactions: self = .shownReactions(try get(.to))
        case .onePicture: self = .onePicture(try get(.on))
        case .pictureLayout: self = .pictureLayout(try uid())
        }
    }

    /// `RoomRecordingMode.kept` drops one person, who is for one visit; a change can still name them.
    private static func word(_ mode: RoomRecordingMode) -> String {
        if case .person(let id) = mode { return "person:\(id)" }
        return mode.kept
    }

    private static func mode(_ word: String) -> RoomRecordingMode? {
        if word.hasPrefix("person:") { return UInt32(word.dropFirst(7)).map(RoomRecordingMode.person) }
        let mode = RoomRecordingMode(kept: word)
        return mode.kept == word ? mode : nil
    }

    /// A list of them, as a chat or a page sends it. Each that can\u{2019}t be read costs itself, with why.
    static func read(_ data: Data) -> (changes: [RoomChange], refused: [String]) {
        struct One: Decodable {
            let result: Result<RoomChange, RoomChangeUnread>
            init(from decoder: Decoder) throws {
                do { result = .success(try RoomChange(from: decoder)) }
                catch let unread as RoomChangeUnread { result = .failure(unread) }
                catch { result = .failure(RoomChangeUnread(reason: "This change is damaged")) }
            }
        }
        guard let list = try? JSONDecoder().decode([One].self, from: data) else {
            return ([], ["This is not a list of changes"])
        }
        var changes: [RoomChange] = [], refused: [String] = []
        for one in list {
            switch one.result {
            case .success(let change): changes.append(change)
            case .failure(let why): refused.append(why.reason)
            }
        }
        return (changes, refused)
    }
}

extension RoomChange {
    /// The one thing this sets: two changes with the same slot cannot both stand.
    var slot: String {
        switch self {
        case .audiencePart(let part, _): return "audiencePart.\(part.rawValue)"
        case .secondPiece(let piece, _): return "secondPiece.\(piece.rawValue)"
        case .screenUse(let use, _): return "screenUse.\(use.rawValue)"
        case .alsoRecord(let mic, _): return "alsoRecord.\(mic)"
        case .makeLayout(_, _, let id): return "makeLayout.\(id)"
        case .display(let screen, _), .displayRole(let screen, _): return "display.\(screen.uuid)"
        case .deleteLayout(let id): return "deleteLayout.\(id)"
        default: return kind.rawValue
        }
    }
}
