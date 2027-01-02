//
//  RoomValues.swift
//  Greenroom Rooms
//
//  The room layer (plans/rooms/PLAN.md, "The room layer"): what a room remembers. The screens know only these
//  values and RoomActions. Foundation only, so the tests compile it.
//
import Foundation

/// The colour that says which room or which person. Never on, off, good or bad.
enum RoomTint: String, Codable, CaseIterable, Equatable {
    case sage, honey, terracotta, oat, wheat
}

/// One colour to a person, the same on their tile, in the lists, on the stage and on the big screens. It goes by
/// name, the one thing all of them know, and is given in the order people are first seen, so those side by side
/// differ.
struct RoomPersonColours {
    /// Yours. Guests come to it only after the other four.
    static let you = RoomTint.sage
    private static let order: [RoomTint] = [.honey, .terracotta, .oat, .wheat, .sage]
    private(set) var given: [String: RoomTint] = [:]

    mutating func tint(for name: String) -> RoomTint {
        if let had = given[name] { return had }
        let next = Self.order[given.count % Self.order.count]
        given[name] = next
        return next
    }

    /// The app's one book. Main thread only.
    static var shared = RoomPersonColours()
}

/// Where the audience screen is plugged in.
enum AudiencePlace: String, Codable, CaseIterable, Equatable {
    case thisMac, presenterLaptop, otherLaptop
}

/// How remote people come in.
enum RemoteEntry: String, Codable, CaseIterable, Equatable {
    /// Saved as "none".
    case nobody = "none"
    case askToComeIn, walkIn
}

/// One value of a list: nil when this build can\u{2019}t read it, so it costs itself and not the list.
struct RoomReadable<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

extension KeyedDecodingContainer {
    /// Nil when it is missing, or is something this build doesn\u{2019}t know.
    func kept<T: Decodable>(_ key: Key) -> T? { try? decodeIfPresent(T.self, forKey: key) }
    func list<T: Decodable>(_ key: Key) -> [T] {
        (try? decodeIfPresent([RoomReadable<T>].self, forKey: key))?.compactMap(\.value) ?? []
    }
}

/// Someone or something marked Keep in this room, such as a paired phone.
struct KeptPerson: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case person, phone, laptop }
    var id: UUID
    var name: String
    var kind: Kind
}

/// What a second or third display is used for. nil in `DisplaySetups` means not asked yet.
enum DisplayUse: String, Codable, Equatable {
    case peopleAndQuestions, audienceScreen, nothing
}

struct DisplaySetups: Codable, Equatable {
    /// What the second display is for; with one display everything is in the window.
    var second: DisplayUse? = nil
    var third: DisplayUse? = nil
}

extension DisplaySetups {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(second: c.kept(.second), third: c.kept(.third))
    }
}

/// When a room repeats, or its one date.
struct RoomSchedule: Codable, Equatable {
    /// Calendar weekdays, 1 is Sunday. Empty means once, on `date`.
    var weekdays: [Int] = []
    var hour: Int = 9
    var minute: Int = 0
    var date: Date? = nil
}

extension RoomSchedule {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(weekdays: c.list(.weekdays), hour: c.kept(.hour) ?? 9, minute: c.kept(.minute) ?? 0, date: c.kept(.date))
    }
}

/// `RoomScreenUses` as saved: a part it can\u{2019}t read gives that part\u{2019}s default.
private struct SavedUses: Decodable {
    let uses: RoomScreenUses
    private enum Key: String, CodingKey { case audience, second, pieces }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        uses = RoomScreenUses(audience: c.kept(.audience) ?? false, second: c.kept(.second) ?? false,
                              pieces: c.contains(.pieces) ? c.list(.pieces) : SecondPiece.first)
    }
}

/// `ScreenAnswer` as saved. What an earlier build kept (`use` and `pieces`) becomes what the display shows, and is
/// still written beside it. One that can\u{2019}t be read costs that display\u{2019}s answer only.
private struct SavedAnswer: Decodable {
    let identity: ScreenIdentity
    var show: DisplayShow?
    var use: ScreenUse?
    var offered: [ScreenUse]
    var choices: [String]
    var pieces: [SecondPiece]?
    var role: String?
    private enum Key: String, CodingKey { case identity, use, show, offered, choices, pieces, role }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        identity = try c.decode(ScreenIdentity.self, forKey: .identity)
        show = c.kept(.show)
        use = c.kept(.use)
        offered = c.contains(.offered) ? c.list(.offered) : RoomScreens.offered
        choices = c.kept(.choices) ?? RoomScreens.offered.map(\.rawValue)
        pieces = c.contains(.pieces) ? c.list(.pieces) : nil
        role = c.kept(.role)
    }

    /// `layout`: the room\u{2019}s audience layout. `room`: what its private displays held. `own`: its own layout.
    func answer(layout: String, room: [SecondPiece], own: String?) -> ScreenAnswer? {
        var made = show
        if made == nil {
            switch use {
            case .audience: made = .audience(layout: layout)
            case .people:
                let held = pieces ?? room
                // The own layout goes with exactly its pieces.
                made = .mine(held, own: Set(held) == Set(room) ? own : nil)
            case .nothing: made = .nothing
            case nil: return nil
            }
        }
        return made.map {
            ScreenAnswer(identity: identity, show: $0, offered: offered, choices: choices,
                         pieces: $0.use == .people ? nil : pieces, role: $0.use == .people ? role : nil)
        }
    }
}

extension ScreenAnswer: Encodable {
    private enum Key: String, CodingKey { case identity, use, show, offered, choices, pieces, role }
    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(identity, forKey: .identity)
        try box.encode(show, forKey: .show)
        try box.encode(use, forKey: .use)
        try box.encode(offered, forKey: .offered)
        try box.encode(choices, forKey: .choices)
        try box.encodeIfPresent(held, forKey: .pieces)
        try box.encodeIfPresent(role, forKey: .role)
    }
}

/// A room\u{2019}s setup: what was chosen in it or in Room settings, and what it starts from next time. Turn it off,
/// Blank, Mute and camera off are for one visit and are not here. Questions, guests, camera, the main microphone and
/// starting to record are on `SavedRoom` itself.
/// The Faces window as this room left it (day 26). Nil parts: never chosen.
struct RoomFacesKept: Codable, Equatable {
    /// False once you close it; else it opens by itself when you share with others in.
    var open: Bool? = nil
    /// Only who is talking.
    var one: Bool? = nil
    /// Its top right corner, as a share of the screen.
    var corner: [Double]? = nil
    /// How wide a face you made: in the line, and as the one who is talking.
    var face: Double? = nil
    var singleFace: Double? = nil
    /// The way you dragged them to run: "column", "row", "grid" or "wide". Nil: by how many there are.
    var run: String? = nil
    /// The window's width and height as kept until day 29; read once (`RoomFacesRules.read`), then gone.
    var fewSize: [Double]? = nil
    var singleSize: [Double]? = nil
}

struct RoomSetup: Codable, Equatable {
    /// What screens are for. Nil: never told, so the room asks once.
    var uses: RoomScreenUses? = nil
    /// What the audience screen is to show.
    var audience = RoomAudienceShow()
    /// Screens this room has seen, and what each was used for.
    var screens: [ScreenAnswer] = []
    var separateRecording = false
    var recordingLayout = RoomRecordingMode.auto
    var alwaysIncludeMe = false
    /// The layouts made in this room, in the order they are offered.
    var ownLayouts: [RoomOwnLayout] = []
    /// The microphones recorded beside the main one. Nil: never chosen here, so the Mac\u{2019}s list.
    var extraMics: [String]? = nil
    /// Seconds counted down before a take, and what is behind you. Nil: not opened yet, so the app\u{2019}s own.
    var countdown: Int? = nil
    var background: RoomBackground? = nil
    /// The audience screen goes on a presenter\u{2019}s laptop when one that can joins: who had it. Nil: it does not.
    var laptop: String? = nil
    /// What you last shared here: offered again when the room opens. Nil: never shared.
    var share: RoomKeptShare? = nil
    /// Which of the room\u{2019}s pictures goes on the audience screen. The pictures themselves are files (`RoomPictureStore`).
    var screenPicture: String? = nil
    /// The room\u{2019}s picture: one of the ten, given once (`RoomArtRules`); and one of its own over it, by its id.
    var art: String? = nil
    var cover: String? = nil
    var faces: RoomFacesKept? = nil
    /// The Gallery window was up. Nil: never chosen.
    var gallery: Bool? = nil
    /// Your windows that everyone sees while you share (`RoomShareSeen`), by name.
    var seen: [String] = []
    /// Your second camera, by its id, with its name for while it is away. Nil: Off.
    var secondCamera: String? = nil
    var secondCameraName: String? = nil
    /// `RoomCallCameras`: what the call sees of the two. Nil: never chosen.
    var callCameras: String? = nil
    /// The room\u{2019}s own layout on My display (`RoomMineLayouts.chosen`). Nil: a ready-made one.
    var mineLayout: String? = nil
    /// The screens of yours (`myScreens`). The first one's layout is `uses.pieces` and `mineLayout`, which an older
    /// build reads; only its id and name are here. The rest are whole.
    var mineID: String? = nil
    var mineName: String? = nil
    var moreScreens: [RoomMyScreen] = []
    /// Day 28: "Reactions" on the audience screen and in the recording. Off until asked for.
    var audienceReactions = false
    var recordingReactions = false
    /// Which of them those two draw (`RoomShownReactions`).
    var shownReactions = RoomShownReactions.standard
    /// Day 29: "Participants see" One picture; and its layout (`RoomPictureLayout`), nil while it is the recording\u{2019}s.
    var onePicture = false
    var pictureLayout: String? = nil

    init() {}

    private enum Key: String, CodingKey { case uses, audience, screens, separateRecording, recordingLayout, alwaysIncludeMe, extraMics
        case countdown, background, laptop, share, screenPicture, faces, gallery, secondCamera, secondCameraName, callCameras, ownLayouts, mineLayout
        case mineID, mineName, moreScreens, audienceReactions, recordingReactions, shownReactions, onePicture, pictureLayout, art, cover, seen }

    /// One damaged part gives that part\u{2019}s default, never a room that does not open.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        uses = (box.kept(.uses) as SavedUses?)?.uses
        audience = (try? box.decode(RoomAudienceShow.self, forKey: .audience)) ?? RoomAudienceShow()
        separateRecording = (try? box.decode(Bool.self, forKey: .separateRecording)) ?? false
        recordingLayout = RoomRecordingMode(kept: (try? box.decode(String.self, forKey: .recordingLayout)) ?? "")
        alwaysIncludeMe = (try? box.decode(Bool.self, forKey: .alwaysIncludeMe)) ?? false
        extraMics = box.kept(.extraMics)
        countdown = box.kept(.countdown)
        background = box.kept(.background)
        laptop = box.kept(.laptop)
        share = box.kept(.share)
        screenPicture = box.kept(.screenPicture)
        art = box.kept(.art)
        cover = box.kept(.cover)
        faces = box.kept(.faces)
        gallery = box.kept(.gallery)
        seen = box.kept(.seen) ?? []
        secondCamera = box.kept(.secondCamera)
        secondCameraName = box.kept(.secondCameraName)
        callCameras = box.kept(.callCameras)
        ownLayouts = box.list(.ownLayouts)
        mineLayout = box.kept(.mineLayout)
        mineID = box.kept(.mineID)
        mineName = box.kept(.mineName)
        moreScreens = box.list(.moreScreens)
        audienceReactions = box.kept(.audienceReactions) ?? false
        recordingReactions = box.kept(.recordingReactions) ?? false
        shownReactions = box.kept(.shownReactions) ?? .standard
        onePicture = box.kept(.onePicture) ?? false
        pictureLayout = box.kept(.pictureLayout)
        screens = answers(box.list(.screens))
        readScreens()
    }

    private func answers(_ saved: [SavedAnswer]) -> [ScreenAnswer] {
        saved.compactMap {
            $0.answer(layout: audience.layout.word, room: uses?.pieces ?? SecondPiece.first, own: mineLayout)
        }
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encodeIfPresent(uses, forKey: .uses)
        try box.encode(audience, forKey: .audience)
        try box.encode(screens, forKey: .screens)
        try box.encode(separateRecording, forKey: .separateRecording)
        try box.encode(recordingLayout.kept, forKey: .recordingLayout)
        try box.encode(alwaysIncludeMe, forKey: .alwaysIncludeMe)
        try box.encodeIfPresent(extraMics, forKey: .extraMics)
        try box.encodeIfPresent(countdown, forKey: .countdown)
        try box.encodeIfPresent(background, forKey: .background)
        try box.encodeIfPresent(laptop, forKey: .laptop)
        try box.encodeIfPresent(share, forKey: .share)
        try box.encodeIfPresent(screenPicture, forKey: .screenPicture)
        try box.encodeIfPresent(art, forKey: .art)
        try box.encodeIfPresent(cover, forKey: .cover)
        try box.encodeIfPresent(faces, forKey: .faces)
        try box.encodeIfPresent(gallery, forKey: .gallery)
        if !seen.isEmpty { try box.encode(seen, forKey: .seen) }
        try box.encodeIfPresent(secondCamera, forKey: .secondCamera)
        try box.encodeIfPresent(secondCameraName, forKey: .secondCameraName)
        try box.encodeIfPresent(callCameras, forKey: .callCameras)
        if !ownLayouts.isEmpty { try box.encode(ownLayouts, forKey: .ownLayouts) }
        try box.encodeIfPresent(mineLayout, forKey: .mineLayout)
        try box.encodeIfPresent(mineID, forKey: .mineID)
        try box.encodeIfPresent(mineName, forKey: .mineName)
        if !moreScreens.isEmpty { try box.encode(moreScreens, forKey: .moreScreens) }
        if audienceReactions { try box.encode(true, forKey: .audienceReactions) }
        if recordingReactions { try box.encode(true, forKey: .recordingReactions) }
        if shownReactions != .standard { try box.encode(shownReactions, forKey: .shownReactions) }
        if onePicture { try box.encode(true, forKey: .onePicture) }
        try box.encodeIfPresent(pictureLayout, forKey: .pictureLayout)
    }

    /// What an earlier build kept in the defaults, read once into the room.
    static func read(_ room: UUID, from defaults: UserDefaults) -> RoomSetup {
        var out = RoomSetup()
        let id = room.uuidString
        if let data = defaults.data(forKey: "rooms.audienceShow.\(id)"),
           let show = try? JSONDecoder().decode(RoomAudienceShow.self, from: data) { out.audience = show }
        if let data = defaults.data(forKey: "rooms.screens.\(id)"),
           let answers = try? JSONDecoder().decode([SavedAnswer].self, from: data) {
            out.screens = out.answers(answers)
        } else if let old = defaults.string(forKey: "rooms.audienceDisplay.\(id)"), !old.isEmpty {
            out.screens = [ScreenAnswer(identity: ScreenIdentity(uuid: old),
                                        show: .audience(layout: out.audience.layout.word))]
        }
        // An old "Nothing" was "Not now": such a room was never told.
        if out.screens.contains(where: { $0.use != .nothing }) {
            out.uses = RoomScreenUses(audience: out.screens.contains { $0.use == .audience },
                                      second: out.screens.contains { $0.use == .people },
                                      pieces: out.screens.compactMap { answer in
                                          if case .mine(let pieces, _) = answer.show { return pieces }
                                          return nil
                                      }.last ?? SecondPiece.first)
        }
        out.readScreens()
        out.alwaysIncludeMe = defaults.bool(forKey: "rooms.alwaysIncludeMe")
        return out
    }
}

/// What is behind you in a room: `CameraBackground`\u{2019}s name, and the picture when it is one: a built-in one\u{2019}s
/// name, or one of the room\u{2019}s own pictures by its key (`RoomPictureRules.key`). "custom\u{2026}", the app\u{2019}s own
/// picture, is copied into the room at its next opening.
struct RoomBackground: Codable, Equatable {
    /// "normal", "blur" or "image", always in small letters: the camera's own names start with a capital, and a
    /// choice kept under one spelling and looked for under the other was ticked but never shown.
    var kind = "normal"
    var picture = ""

    init(kind: String = "normal", picture: String = "") {
        self.kind = kind.lowercased()
        self.picture = picture
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decodeIfPresent(String.self, forKey: .kind) ?? "normal",
                  picture: try c.decodeIfPresent(String.self, forKey: .picture) ?? "")
    }
}

extension RoomRecordingMode {
    private static let named: [(String, RoomRecordingMode)] = [
        ("auto", .auto), ("activeSpeaker", .activeSpeaker), ("screenAndSpeaker", .screenAndSpeaker),
        ("sideBySide", .sideBySide), ("everyone", .everyone), ("screenOnly", .screenOnly), ("justMe", .justMe),
        ("screenAndMe", .screenAndMe), ("meCorner", .meCorner), ("audience", .audience),
    ]
    /// The name a room keeps. One person is for the visit they were picked in: their number means nobody later.
    var kept: String {
        if case .own(let id) = self { return Self.ownWord + id }
        return Self.named.first { $0.1 == self }?.0 ?? "auto"
    }
    init(kept: String) {
        if kept.hasPrefix(Self.ownWord) { self = .own(String(kept.dropFirst(Self.ownWord.count))) }
        else { self = Self.named.first { $0.0 == kept }?.1 ?? .auto }
    }
    private static let ownWord = "own:"
}

/// What a room remembers. Saved as rooms.json in AppIdentity's app data folder.
struct SavedRoom: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var tint: RoomTint = .sage
    /// nil is off.
    var audienceScreen: AudiencePlace? = nil
    var questionsOn: Bool = false
    var remotePeople: RemoteEntry = .nobody
    var layoutID: String? = nil
    var cameraUID: String? = nil
    var micUID: String? = nil
    /// The call\u{2019}s speaker (`RoomSpeaker`), and "Only you may share" there: nil leaves each as it is.
    var speakerUID: String? = nil, onlyYouShare: Bool? = nil
    /// "Carry on without a camera" was chosen here, and the camera still can't be used.
    var withoutCamera: Bool = false
    var keptPeople: [KeptPerson] = []
    var displays = DisplaySetups()
    /// Bundle ids.
    var appsToOpen: [String] = []
    var recordOnOpen: Bool = false
    /// "Control from the web": nil is on, and is never written.
    var webControl: Bool? = nil
    /// "Keep the last 5 minutes": nil is on, and is never written.
    var keepsLastFive: Bool? = nil
    /// "Let people in automatically": nil is off, and is never written.
    var autoAdmit: Bool? = nil
    /// "Say it runs on Greenroom" (`RoomRunsOn`): off unless true.
    var saysRunsOn: Bool? = nil
    /// Your own room, which is never deleted (`RoomPersonal`): true or nil, and nil is never written.
    var personal: Bool? = nil
    var isPersonal: Bool { personal == true }
    /// It came here from the web: true or nil. Such a room is never taken for a spare one this Mac made.
    var fromWeb: Bool? = nil
    var schedule: RoomSchedule? = nil
    var lastUsed: Date? = nil
    /// When it was opened, newest first, for the habits the rooms page finds (`RoomHabitRules`). Stays on this Mac.
    @RoomOpens var openedAt: [Date] = []
    /// Session folder names, newest first.
    var sessionIDs: [String] = []
    // What the floor plan is drawn from, kept from the last session.
    var lastPeople: Int = 1
    var lastAudience: Int = 0
    var lastRemote: Int = 0
    var lastShared: Bool = false
    /// The room's own guest link, once a guest has been added. Carries the passcode: never logged.
    var guestLink: RoomGuestLink? = nil
    /// "Use my personal meeting link": nil is off. The room's own link above is kept for when it is off again.
    var personalLink: RoomGuestLink? = nil
    /// Its own simple link, as the service last said (`RoomNameLink`). Never copied with the room.
    var simpleLink: RoomSimpleLink? = nil
    /// The link this room gives out.
    var linkGiven: RoomGuestLink? { personalLink ?? guestLink }
    /// Nil only until an earlier build\u{2019}s choices have been read into it.
    var setup: RoomSetup? = nil

    init(id: UUID = UUID(), name: String, tint: RoomTint = .sage) {
        self.id = id
        self.name = name
        self.tint = tint
    }

    mutating func opened(at date: Date) {
        lastUsed = date
        openedAt = RoomHabitRules.adding(date, to: openedAt)
    }

    /// A file written by an older or newer build still loads: a value that is missing or unknown gives its default.
    /// Only a room with no id is lost.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = c.kept(.name) ?? "Room"
        tint = c.kept(.tint) ?? .sage
        audienceScreen = c.kept(.audienceScreen)
        questionsOn = c.kept(.questionsOn) ?? false
        remotePeople = c.kept(.remotePeople) ?? .nobody
        layoutID = c.kept(.layoutID)
        cameraUID = c.kept(.cameraUID)
        micUID = c.kept(.micUID)
        (speakerUID, onlyYouShare) = (c.kept(.speakerUID), c.kept(.onlyYouShare))
        withoutCamera = c.kept(.withoutCamera) ?? false
        keptPeople = c.list(.keptPeople)
        displays = c.kept(.displays) ?? DisplaySetups()
        appsToOpen = c.list(.appsToOpen)
        recordOnOpen = c.kept(.recordOnOpen) ?? false
        webControl = c.kept(.webControl)
        keepsLastFive = c.kept(.keepsLastFive)
        autoAdmit = c.kept(.autoAdmit)
        saysRunsOn = c.kept(.saysRunsOn)
        personal = c.kept(.personal)
        fromWeb = c.kept(.fromWeb)
        schedule = c.kept(.schedule)
        lastUsed = c.kept(.lastUsed)
        sessionIDs = c.list(.sessionIDs)
        // Not there: a file from before, so what the recordings' names say, once.
        openedAt = c.contains(.openedAt) ? c.list(.openedAt)
            : RoomHabitRules.seeded(folders: sessionIDs, calendar: .current)
        lastPeople = c.kept(.lastPeople) ?? 1
        lastAudience = c.kept(.lastAudience) ?? 0
        lastRemote = c.kept(.lastRemote) ?? 0
        lastShared = c.kept(.lastShared) ?? false
        guestLink = c.kept(.guestLink)
        personalLink = c.kept(.personalLink)
        simpleLink = c.kept(.simpleLink)
        if c.contains(.setup) { setup = c.kept(.setup) ?? RoomSetup() }
    }
}
