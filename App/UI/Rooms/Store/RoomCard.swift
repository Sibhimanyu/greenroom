//
//  RoomCard.swift
//  Greenroom Rooms
//
//  The part of a room that means the same on any Mac (plans/rooms/briefs/day-27-rooms-on-the-web.md): what the web
//  shows and what a shared room carries. `make` reads it off a room; `changes` says what `RoomChanger` is to do
//  with one that came in. Never in a card: links and passcodes, devices and screens, the room's own pictures,
//  people, apps, recordings, when it was used. Of its picture: which of
//  the ten, and only that there is one of its own. Pure: Foundation only.
//

import Foundation

/// Any JSON value: a field this build does not know is kept and passed on as it came.
enum RoomJSON: Equatable, Codable {
    case null, bool(Bool), int(Int), number(Double), string(String), list([RoomJSON]), object([String: RoomJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([RoomJSON].self) { self = .list(v) }
        else { self = .object(try c.decode([String: RoomJSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .list(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    var flag: Bool? { if case .bool(let v) = self { return v }; return nil }
    var whole: Int? { if case .int(let v) = self { return v }; return nil }
    var word: String? { if case .string(let v) = self { return v }; return nil }
    var words: [String]? {
        guard case .list(let v) = self else { return nil }
        return v.compactMap(\.word)
    }

    /// Anything Codable, as a value of this kind.
    static func of<T: Encodable>(_ value: T) -> RoomJSON? {
        (try? JSONEncoder().encode(value)).flatMap { try? JSONDecoder().decode(RoomJSON.self, from: $0) }
    }

    func read<T: Decodable>(_ type: T.Type) -> T? {
        (try? JSONEncoder().encode(self)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}

struct RoomWebCard: Equatable, Codable {
    var v = 1
    var name: String
    var fields: [String: RoomJSON]

    init(name: String, fields: [String: RoomJSON] = [:]) {
        self.name = name
        self.fields = fields
    }

    private enum Key: String, CodingKey { case v, name, fields }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        v = (try? c.decode(Int.self, forKey: .v)) ?? 1
        name = try c.decode(String.self, forKey: .name)
        fields = try c.decode([String: RoomJSON].self, forKey: .fields)
    }

    enum Field: String, CaseIterable {
        case questions, guests, recordOnOpen, keepsLastFive, autoAdmit, saysRunsOn, shareOnOpen, presenterLaptop, includeMe, separateRecording, recordingLayout,
             ownLayouts, audienceLayout, audienceParts, audienceScreen, secondDisplay, secondPieces, countdown,
             background, callCameras, onePicture, pictureLayout, picture, ownPicture
    }

    /// The pictures a room may have, files of App/Pictures. A room keeps one (`RoomArtRules`); a card from before it
    /// did shows one by its kind, else one of the last five, kept steady by its id. The web\u{2019}s rule is the same
    /// (server/short-link/site/rooms/rules.js, `R.photo`): both read server/questions/test/room-photos.json.
    static let photos = ["chalkboard", "two-armchairs", "round-table", "laptop", "microphone",
                         "workshop-table", "lectern", "planner", "small-meeting", "auditorium"]

    static func photo(id: String, recordingLayout: String?, shareOnOpen: Bool, picture: String? = nil) -> String {
        if let picture = RoomArtRules.valid(picture) { return picture }
        switch recordingLayout {
        case "justMe": return "microphone"
        case "screenOnly": return "laptop"
        case "sideBySide": return "two-armchairs"
        case "everyone": return "round-table"
        case "screenAndSpeaker": return "chalkboard"
        default: break
        }
        if shareOnOpen { return "chalkboard" }
        // The web adds up the id as it writes it: upper case, "-" left out.
        let sum = id.uppercased().replacingOccurrences(of: "-", with: "").utf16.reduce(0) { $0 + Int($1) }
        return photos[5 + sum % 5]
    }

    /// The photo of a room here: from the fields its card carries (`make`).
    static func photo(of room: SavedRoom) -> String {
        let setup = room.setup ?? RoomSetup()
        return photo(id: room.id.uuidString, recordingLayout: setup.recordingLayout.kept,
                     shareOnOpen: setup.share?.on == true, picture: setup.art)
    }

    /// The service takes no more.
    static let longest = 9000
    static let longestName = 80

    var size: Int {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self).utf16.count } ?? .max
    }

    static func make(_ room: SavedRoom) -> RoomWebCard {
        let setup = room.setup ?? RoomSetup()
        var fields: [Field: RoomJSON] = [
            .questions: .bool(room.questionsOn),
            .guests: .bool(room.remotePeople != .nobody),
            .recordOnOpen: .bool(room.recordOnOpen),
            .keepsLastFive: .bool(room.keepsLastFive != false),
            .autoAdmit: .bool(room.autoAdmit == true),
            .saysRunsOn: .bool(room.saysRunsOn == true),
            .shareOnOpen: .bool(setup.share?.on == true),
            .presenterLaptop: .bool(setup.laptop != nil),
            .includeMe: .bool(setup.alwaysIncludeMe),
            .separateRecording: .bool(setup.separateRecording),
            .recordingLayout: .string(setup.recordingLayout.kept),
            .audienceLayout: .string(setup.audience.layout.word),
            .audienceParts: .list(setup.audience.wanted.map(\.rawValue).sorted().map(RoomJSON.string)),
            .onePicture: .bool(setup.onePicture),
            .pictureLayout: .string(setup.pictureLayout ?? RoomPictureLayout.sameWord),
        ]
        if let layouts = RoomJSON.of(setup.ownLayouts.map(withoutPictures)) { fields[.ownLayouts] = layouts }
        if let uses = setup.uses {
            fields[.audienceScreen] = .bool(uses.audience)
            fields[.secondDisplay] = .bool(uses.second)
            fields[.secondPieces] = .list(uses.pieces.map { .string($0.rawValue) })
        }
        if let countdown = setup.countdown { fields[.countdown] = .int(countdown) }
        if let art = RoomArtRules.valid(setup.art) { fields[.picture] = .string(art) }
        // The file stays here: the web is only told that there is one.
        if setup.cover != nil { fields[.ownPicture] = .bool(true) }
        if let word = setup.background.flatMap(backgroundWord) { fields[.background] = .string(word) }
        if let call = setup.callCameras { fields[.callCameras] = .string(call) }
        var card = RoomWebCard(name: String(room.name.prefix(longestName)),
                            fields: Dictionary(uniqueKeysWithValues: fields.map { ($0.key.rawValue, $0.value) }))
        // Not a setting: said only of your own room, and never asked of a room by `changes`.
        if room.isPersonal { card.fields[RoomPersonal.field] = .bool(true) }
        // Too many layouts for the service: they stay on this Mac, the rest goes.
        if card.size > longest { card.fields[Field.ownLayouts.rawValue] = nil }
        return card
    }

    /// A part\u{2019}s picture may be a file of this room on this Mac: only a built-in name or a panel travels.
    private static func withoutPictures(_ layout: RoomOwnLayout) -> RoomOwnLayout {
        var out = layout
        // The service takes no longer name.
        out.name = String(out.name.prefix(longestName))
        for i in out.parts.indices where !travels(out.parts[i].picture) { out.parts[i].picture = nil }
        return out
    }

    static func travels(_ picture: String?) -> Bool {
        guard let picture else { return true }
        return CameraBackgroundPreset(rawValue: picture) != nil || RoomPanelKind(key: picture) != nil
    }

    /// Nil for a picture that is a file of this Mac or this room.
    static func backgroundWord(_ background: RoomBackground) -> String? {
        switch background.kind {
        case "normal", "blur": return background.kind
        default: return CameraBackgroundPreset(rawValue: background.picture).map { CameraBackgroundPreset.shown($0.rawValue) }
        }
    }

    /// What `RoomChanger` is to do so that `room` has these fields. A field that is null or unreadable asks for
    /// nothing: this Mac\u{2019}s own stays. `name` nil: the name stays. `hasPicture`: the room has a picture of its own.
    static func changes(name: String?, fields: [String: RoomJSON], in room: SavedRoom,
                        hasPicture: Bool = false) -> [RoomChange] {
        let setup = room.setup ?? RoomSetup()
        /// A layout with a picture the room does not have: what else is in it, else the room. Never an empty screen.
        func shown(_ layout: RoomAudienceLayout) -> RoomAudienceLayout {
            guard !hasPicture, case .parts(var parts) = layout, parts.remove(.picture) != nil else { return layout }
            return parts.isEmpty || parts == [.room] ? .room : .parts(parts)
        }
        var out: [RoomChange] = []
        func value(_ field: Field) -> RoomJSON? { fields[field.rawValue] }
        func flag(_ field: Field, _ make: (Bool) -> RoomChange) {
            if let on = value(field)?.flag { out.append(make(on)) }
        }
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty, name != String(room.name.prefix(longestName)) {
            out.append(.name(String(name.prefix(longestName))))
        }
        if case .list(let incoming)? = value(.ownLayouts) {
            var kept: Set<String> = []
            for layout in incoming.compactMap({ $0.read(RoomOwnLayout.self) }) where !kept.contains(layout.id) {
                kept.insert(layout.id)
                // A file of another Mac means nothing here; the ones here were never sent, and stay.
                var made = withoutPictures(layout)
                let here = setup.ownLayouts.first { $0.id == layout.id }
                for i in made.parts.indices where made.parts[i].picture == nil {
                    made.parts[i].picture = here?.part(made.parts[i].id)?.picture
                }
                if made != here { out.append(.saveLayout(made)) }
            }
            // One that could not be read is not a deleted one.
            if incoming.count == kept.count {
                out += setup.ownLayouts.filter { !kept.contains($0.id) }.map { .deleteLayout($0.id) }
            }
        }
        flag(.questions, RoomChange.questions)
        flag(.guests, RoomChange.guests)
        flag(.recordOnOpen, RoomChange.recordOnOpen)
        flag(.keepsLastFive, RoomChange.keepsLastFive)
        flag(.autoAdmit, RoomChange.autoAdmit)
        flag(.saysRunsOn, RoomChange.saysRunsOn)
        flag(.shareOnOpen, RoomChange.shareOnOpen)
        flag(.presenterLaptop, RoomChange.presenterLaptop)
        flag(.includeMe, RoomChange.includeMe)
        flag(.separateRecording, RoomChange.separateRecording)
        if let word = value(.recordingLayout)?.word {
            let mode = RoomRecordingMode(kept: word)
            if mode.kept == word { out.append(.recordingLayout(mode)) }
        }
        flag(.audienceScreen) { .screenUse(.audience, on: $0) }
        flag(.secondDisplay) { .screenUse(.people, on: $0) }
        if let pieces = value(.secondPieces)?.words {
            out += SecondPiece.allCases.map { .secondPiece($0, on: pieces.contains($0.rawValue)) }
        }
        // The layout says all; the parts only where it is not sent.
        if let word = value(.audienceLayout)?.word {
            if let layout = RoomAudienceLayout(word: word) { out.append(.audienceLayout(shown(layout))) }
        } else if let parts = value(.audienceParts)?.words {
            let known = Set(parts.compactMap(RoomAudiencePart.init(rawValue:)))
            out.append(.audienceLayout(shown(known == [.room] ? .room : .parts(known))))
        }
        if let seconds = value(.countdown)?.whole, (0...60).contains(seconds) { out.append(.countdown(seconds)) }
        if let word = value(.background)?.word,
           ["normal", "blur"].contains(word) || CameraBackgroundPreset(rawValue: word) != nil {
            out.append(.background(word))
        }
        if let call = value(.callCameras)?.word.flatMap(RoomCallCameras.init(rawValue:)) { out.append(.callCameras(call)) }
        // A picture chosen elsewhere takes the place of one of this Mac\u{2019}s own, and so does taking it off there.
        let art = RoomWebCard.photo(of: room), tookOff = value(.ownPicture)?.flag == false
        if let word = RoomArtRules.valid(value(.picture)?.word), word != art || tookOff {
            out.append(.picture(word))
        } else if tookOff, setup.cover != nil {
            out.append(.picture(art))
        }
        flag(.onePicture, RoomChange.onePicture)
        if let word = value(.pictureLayout)?.word {
            out.append(.pictureLayout(word == RoomPictureLayout.sameWord ? nil : word))
        }
        return out
    }
}
