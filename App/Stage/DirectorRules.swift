//
//  DirectorRules.swift
//  Greenroom
//
//  The pure parts of the recording director (docs/specs/studio-recording.md,
//  R11 to R15): the shots, where each source is drawn in the 1920x1080
//  program, who the active speaker is and for how long, the cross-fade, and
//  which picture the meeting and the recorder take. Foundation and CoreGraphics
//  only; the tests compile this file as it is. The Nothing-share surface rule
//  (R11.2) lives with the surface model in App/Meeting/MeetingSurface.swift.
//

import CoreGraphics
import Foundation

enum Corner: String, Codable, Equatable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
}

/// R73: which person fills a role of a scene, by Zoom user id (`SpeakerDwell.owner` for the owner). A role named here shows that
/// person whether or not their camera is on (a name card then), instead of whoever has the role right now. One person is the
/// Active speaker scene cast with one person; Side by side is cast with two; Share + X is Share + camera cast with the sharer's
/// box filled by X. Only the three people roles can be cast.
struct ShotCast: Codable, Equatable {
    var activeSpeaker: UInt32?
    var secondSpeaker: UInt32?
    var sharer: UInt32?

    init(activeSpeaker: UInt32? = nil, secondSpeaker: UInt32? = nil, sharer: UInt32? = nil) {
        self.activeSpeaker = activeSpeaker
        self.secondSpeaker = secondSpeaker
        self.sharer = sharer
    }

    var isEmpty: Bool { activeSpeaker == nil && secondSpeaker == nil && sharer == nil }

    func person(for role: ShotRole) -> UInt32? {
        switch role {
        case .activeSpeaker: return activeSpeaker
        case .secondSpeaker: return secondSpeaker
        case .sharer: return sharer
        default: return nil
        }
    }

    /// The people named, in role order.
    var people: [UInt32] { [activeSpeaker, secondSpeaker, sharer].compactMap { $0 } }
}

/// One arrangement of sources (R13.1, R73): a scene's design, optionally cast. There is no other representation of a scene: the
/// built-in scenes are designs (`ShotBuiltIns`), and the per-person shots are a built-in design with a cast. The old
/// named-case shots survive only as the constructors below.
struct Shot: Equatable {
    var design: ShotDesign
    var cast = ShotCast()

    init(_ design: ShotDesign, cast: ShotCast = ShotCast()) {
        self.design = design
        self.cast = cast
    }

    // MARK: Constructors (the built-in scenes and the per-person shots)

    private static func builtIn(_ id: String) -> ShotDesign { ShotBuiltIns.design(id) ?? ShotDesign(id: id, name: id) }

    static var activeSpeaker: Shot { Shot(builtIn(ShotBuiltIns.activeSpeakerID)) }
    static var everyone: Shot { Shot(builtIn(ShotBuiltIns.everyoneID)) }
    static var myStage: Shot { Shot(builtIn(ShotBuiltIns.myStageID)) }
    static func design(_ design: ShotDesign) -> Shot { Shot(design) }

    /// The Active speaker scene with its one box filled by `id`.
    static func onePerson(_ id: UInt32) -> Shot { Shot(builtIn(ShotBuiltIns.activeSpeakerID), cast: ShotCast(activeSpeaker: id)) }

    /// The Side by side scene with `a` on the left and `b` on the right.
    static func sideBySide(_ a: UInt32, _ b: UInt32) -> Shot {
        Shot(builtIn(ShotBuiltIns.sideBySideID), cast: ShotCast(activeSpeaker: a, secondSpeaker: b))
    }

    /// The Share + camera scene with the corner camera in `corner` at `widthFraction` of the width, filled by `personID`
    /// (nil: whoever the scene's Sharer's camera role has).
    static func shareAndCamera(personID: UInt32?, corner: Corner, widthFraction: Double) -> Shot {
        Shot(builtIn(ShotBuiltIns.shareCameraID), cast: ShotCast(sharer: personID))
            .movingCorner(to: corner, widthFraction: widthFraction)
    }

    // MARK: Reading

    /// The panel's plain label.
    var label: String {
        if design.id == ShotBuiltIns.activeSpeakerID, cast.activeSpeaker != nil { return "One person" }
        return design.name
    }

    /// R33: a shot that moves with who speaks (a design with a speaker box nobody was cast for).
    var followsSpeaker: Bool {
        design.boxes.contains { ($0.role == .activeSpeaker && cast.activeSpeaker == nil) || ($0.role == .secondSpeaker && cast.secondSpeaker == nil) }
    }

    /// The Zoom users the shot names, in order.
    var people: [UInt32] { cast.people }

    /// R30.8, R35.6: this is the Share + camera scene (built-in or an edited copy of it): the one that is cut away from when
    /// the share ends, and that a share starting lines up.
    var isShareScene: Bool { design.id == ShotBuiltIns.shareCameraID }

    /// R20.3: where the corner camera of a Share + camera shot sits: read from the scene's Sharer's camera box.
    var cornerCamera: (corner: Corner, widthFraction: Double)? {
        guard isShareScene, let box = design.boxes.first(where: { $0.role == .sharer }) else { return nil }
        let left = box.rect.x + box.rect.w / 2 < 0.5, top = box.rect.y + box.rect.h / 2 < 0.5
        let corner: Corner = top ? (left ? .topLeft : .topRight) : (left ? .bottomLeft : .bottomRight)
        return (corner, box.rect.w)
    }

    /// The same shot with the corner camera in `corner` at `widthFraction` (clamped to 0.1 to 0.5). Unchanged unless this is
    /// the Share + camera scene.
    func movingCorner(to corner: Corner, widthFraction: Double) -> Shot {
        guard isShareScene, let at = design.boxes.firstIndex(where: { $0.role == .sharer }) else { return self }
        var out = self
        out.design.boxes[at].rect = ShotStandard.cornerRect(corner: corner, widthFraction: widthFraction)
        return out
    }
}

/// What the panel has chosen for the corner camera of a Share + camera shot (R14.2, R20.3).
struct ShotChoices: Equatable {
    var corner: Corner = DirectorRules.defaultCorner
    var widthFraction: Double = DirectorRules.defaultWidthFraction
}

// MARK: Shots saved or sent before R73

extension Shot: Codable {
    private enum Keys: String, CodingKey { case design, cast, activeSpeaker, onePerson, shareAndCamera, sideBySide, everyone, myStage }
    private struct Pair: Decodable { var _0: UInt32; var _1: UInt32? }
    private struct Wrapped: Decodable { var _0: ShotDesign }
    private struct Share: Decodable { var personID: UInt32?; var corner: Corner; var widthFraction: Double }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(design, forKey: .design)
        if !cast.isEmpty { try c.encode(cast, forKey: .cast) }
    }

    /// The new form (`design`, `cast`), or the old synthesized enum form (`{"onePerson":{"_0":7}}` and the others), so a Shot
    /// written by any earlier build still reads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let design = try? c.decode(ShotDesign.self, forKey: .design) {
            self.init(design, cast: try c.decodeIfPresent(ShotCast.self, forKey: .cast) ?? ShotCast())
        } else if let old = try? c.decode(Wrapped.self, forKey: .design) {
            self.init(old._0)
        } else if c.contains(.activeSpeaker) { self = .activeSpeaker }
        else if c.contains(.everyone) { self = .everyone }
        else if c.contains(.myStage) { self = .myStage }
        else if let one = try? c.decode(Pair.self, forKey: .onePerson) { self = .onePerson(one._0) }
        else if let two = try? c.decode(Pair.self, forKey: .sideBySide), let b = two._1 { self = .sideBySide(two._0, b) }
        else if let share = try? c.decode(Share.self, forKey: .shareAndCamera) {
            self = .shareAndCamera(personID: share.personID, corner: share.corner, widthFraction: share.widthFraction)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown shot"))
        }
    }
}

enum ProgramSource: Equatable, Hashable {
    case person(UInt32)
    case share
    case ownerCamera
    /// R61.1: one camera of the owner, alone (Record mode's Camera 1 and Camera 2 pieces), not the two-camera picture.
    case camera1, camera2
    case ownerScreen
    case stage
}

struct ProgramCell: Equatable {
    let source: ProgramSource
    let rect: CGRect
}

/// Greenroom Rooms: someone with the camera off is a tile all the same, their initials on their colour.
struct FaceTile: Equatable {
    struct Colour: Equatable { var red, green, blue: Double }
    var initials: String
    var colour: Colour
    var ink: Colour

    /// The first letters of the first two words that have one ("Sibhi -8A" is SA), or the first two letters: as the
    /// room's own people list has it.
    static func initials(_ name: String) -> String {
        let words = name.split(separator: " ").map { $0.drop { !$0.isLetter } }.filter { !$0.isEmpty }
        if words.count > 1 { return words.prefix(2).map { String($0.prefix(1)) }.joined().uppercased() }
        return String((words.first ?? name[...]).prefix(2)).uppercased()
    }
}

/// What a room\u{2019}s picture is drawn with: the sand under and around the tiles, the deeper sand of a tile with no
/// picture, the ink of names and letters, and your name.
struct RoomLook: Equatable {
    var ground: FaceTile.Colour
    var deep: FaceTile.Colour
    var ink: FaceTile.Colour
    var owner: String
    /// The edge round whoever is talking.
    var talking = FaceTile.Colour(red: 0.373, green: 0.659, blue: 0.235)
}

/// What there is to draw right now. `people` is every other person with a
/// camera on, most recent speaker first.
struct DirectorSources: Equatable {
    var people: [UInt32]
    /// R140, R141: the other people in an Everyone box, in the grid's own order, hidden ones left out; nil when
    /// no order is kept (then `people`).
    var everyone: [UInt32]?
    var ownerCameraOn: Bool
    var ownerScreenOn: Bool
    var shareOn: Bool
    /// The dwelled active speaker (`SpeakerDwell`); `SpeakerDwell.owner` for the owner.
    var speaker: UInt32?
    /// R33: who spoke most recently, newest first (ids as Zoom gave them, the owner as `SpeakerDwell.owner`).
    var recent: [UInt32]
    /// R33: whose share it is (`SpeakerDwell.owner` for the owner's own); nil when nobody shares or it is not known.
    var sharer: UInt32?
    /// R33, R133: there is a meeting chat and reactions, so a Chat box resolves (R149.9: no Reactions box is saved). NOT the switches: a box
    /// shows whatever they say (`OverlaySettings.effective`).
    var chatOn: Bool
    var reactionsOn: Bool
    /// R34: Camera 2 has a fresh frame right now.
    var camera2On: Bool
    /// In a room with guests your camera being off keeps your place: the Everyone grid draws your name.
    var keepsOwnerPlace = false
    /// In a room the Everyone grid's last row is centred, not left with a hole at its end.
    var centresLastRow = false
    /// In a room, who is drawn as their initials because their camera is off (you as `SpeakerDwell.owner`). Empty
    /// everywhere else.
    var faces: [UInt32: FaceTile] = [:]
    /// Set in a room: the picture takes the room\u{2019}s look (`RoomStageLook`).
    var look: RoomLook?

    init(people: [UInt32] = [], ownerCameraOn: Bool = false, ownerScreenOn: Bool = false,
         shareOn: Bool = false, speaker: UInt32? = nil, recent: [UInt32] = [], sharer: UInt32? = nil,
         chatOn: Bool = false, reactionsOn: Bool = false, camera2On: Bool = false, everyone: [UInt32]? = nil) {
        self.everyone = everyone
        self.camera2On = camera2On
        self.recent = recent
        self.sharer = sharer
        self.chatOn = chatOn
        self.reactionsOn = reactionsOn
        self.people = people
        self.ownerCameraOn = ownerCameraOn
        self.ownerScreenOn = ownerScreenOn
        self.shareOn = shareOn
        self.speaker = speaker
    }
}

/// R123: what the program draws from, decided from the Room (what exists) and what the program holds (pictures).
/// P1: someone else's share is drawn only once its first picture has arrived, and the last picture is held, however old,
/// until the Room says the share ended. P2: my camera box stays while the camera setting is on, with or without a picture
/// (the drawing falls to the owner's name card); camera off drops it.
enum ProgramFreshnessRules {
    /// What the program itself knows right now.
    struct Live: Equatable {
        /// The program holds a share picture (it arrived and was not dropped by the share ending).
        var sharePictureHeld = false
        var ownerScreenOn = false
        var camera2On = false
        var speaker: UInt32?
        var recent: [UInt32] = []
        var chatOn = false
        var reactionsOn = false
    }

    /// `seats` is the program's own Everyone order (R140), brought up to date here.
    static func sources(room: Room, live: Live, seats: inout EveryoneSeats) -> DirectorSources {
        let onCamera = room.others.filter(\.cameraOn).map(\.id)
        let everyone = seats.update(present: EveryoneSeats.eligible(others: room.others, hidden: room.hidden,
                                                                    cameraOffToo: room.showsCameraOff),
                                    speaker: live.speaker, recent: live.recent)
        var sources = DirectorSources(
            people: DirectorRules.peopleOrder(onCamera: onCamera, recentSpeakers: live.recent),
            ownerCameraOn: room.owner.cameraOn, ownerScreenOn: live.ownerScreenOn,
            shareOn: room.hasRemoteShare && live.sharePictureHeld,
            speaker: live.speaker, recent: live.recent, sharer: room.share?.sharerID,
            chatOn: live.chatOn, reactionsOn: live.reactionsOn, camera2On: live.camera2On, everyone: everyone)
        sources.keepsOwnerPlace = room.showsCameraOff && !room.owner.cameraOn && !room.others.isEmpty
        sources.centresLastRow = room.showsCameraOff
        if let faces = room.faces {
            sources.look = RoomLook(ground: faces.ground, deep: faces.deep, ink: faces.ink, owner: faces.ownerName)
            sources.look?.talking = faces.talking
            let mine = room.owner.name == "You" ? faces.ownerName : room.owner.name
            if !room.owner.cameraOn {
                sources.faces[SpeakerDwell.owner] = FaceTile(initials: FaceTile.initials(mine), colour: faces.you, ink: faces.ink)
            }
            for person in room.others where !person.cameraOn {
                sources.faces[person.id] = FaceTile(initials: FaceTile.initials(person.name), colour: faces.named[person.name] ?? faces.guest, ink: faces.ink)
            }
        }
        return sources
    }

    /// Whether the held share frame is drawn: while the Room has someone else's share, whatever the frame's age.
    static func drawsShareFrame(room: Room, hasFrame: Bool, frameSource: UInt32? = nil) -> Bool {
        hasFrame && room.hasRemoteShare && frameIsOfTheShare(room: room, frameSource: frameSource)
    }

    /// A held frame belongs to the share the Room has now: a share frame's `userID` is its source id, and when Bob's
    /// share replaces Ana's between ticks Ana's last frame must not be drawn under Bob's name (he is "waiting").
    /// No frame source given, or the Room does not know the share's source: nothing says it is another share.
    static func frameIsOfTheShare(room: Room, frameSource: UInt32?) -> Bool {
        guard let frameSource, let source = room.shareSourceID else { return true }
        return frameSource == source
    }

    /// Greenroom Rooms: while a direct guest\u{2019}s screen is the share, the call\u{2019}s share frames wait aside, so
    /// they never write over it. Everyday rooms have no direct guest: every frame is taken.
    static func takesShareFrame(room: Room, source: UInt32) -> Bool {
        guard let shown = room.shareSourceID, GuestLinkRules.isDirect(shown) else { return true }
        return GuestLinkRules.isDirect(source)
    }

    /// Whether the held share frame is kept (false: the share ended, drop it so the next share waits for its own picture).
    static func keepsShareFrame(room: Room, frameSource: UInt32? = nil) -> Bool {
        room.hasRemoteShare && frameIsOfTheShare(room: room, frameSource: frameSource)
    }
}

enum DirectorFeed: Equatable { case stage, program }

enum DirectorRules {
    static let programSize = CGSize(width: 1920, height: 1080)
    /// R13.3: a speaker stays on screen at least this long before a cut.
    static let speakerDwell: TimeInterval = 2.0
    /// R13.4
    static let fadeSeconds: TimeInterval = 0.3
    static let defaultCorner: Corner = .bottomRight
    static let defaultWidthFraction = 0.25
    /// R71: the corner camera keeps the standard margin (`ShotStandard.margin` of the width; the same pixels vertically).
    static let margin: CGFloat = CGFloat(ShotStandard.margin) * programSize.width
    static let maxGridCells = 9

    private static var frame: CGRect { CGRect(origin: .zero, size: programSize) }

    /// R137: the columns that make `count` 16:9 pictures biggest in a box of this size: two people in a tall box stack, in a
    /// wide one they sit side by side. A tie goes to more columns, so a full 16:9 frame keeps R13.1's grids.
    static func gridColumns(for count: Int, in size: CGSize) -> Int {
        let n = max(count, 1)
        func width(_ cols: Int) -> CGFloat {
            let rows = (n + cols - 1) / cols
            return min(size.width / CGFloat(cols), size.height / CGFloat(rows) * 16 / 9)
        }
        return (1...n).reduce(1) { best, cols in width(cols) >= width(best) - 0.5 ? cols : best }
    }

    /// Share + camera: the camera's rectangle in program space (top-left origin), a margin in from its corner
    /// on both sides, so it sits fully inside the frame and clear of the preview tiles' rounded corners (R32.3).
    static func cornerCameraRect(corner: Corner, widthFraction: Double) -> CGRect {
        let f = min(max(widthFraction, 0.1), 0.5)
        let w = programSize.width * f
        let h = w * 9 / 16
        let x = (corner == .topLeft || corner == .bottomLeft) ? margin : programSize.width - margin - w
        let y = (corner == .topLeft || corner == .topRight) ? margin : programSize.height - margin - h
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Ordered cells to draw, back to front: the one resolver (`ShotDesignRules.resolve`) read as cells.
    static func layout(for shot: Shot, sources: DirectorSources) -> [ProgramCell] {
        ShotDesignRules.cells(of: ShotDesignRules.resolve(shot, sources))
    }

    /// R13.1, R137: `list` (at most nine pictures) as a grid that suits `area`'s shape, each 16:9 and centred
    /// in its slot. Used by Everyone and by a shot design's Everyone box (R33).
    static func gridCells(of list: [ProgramSource], in area: CGRect) -> [ProgramCell] {
        let cols = gridColumns(for: list.count, in: area.size)
        let rows = (max(list.count, 1) + cols - 1) / cols
        let slotW = area.width / CGFloat(cols)
        let slotH = area.height / CGFloat(rows)
        var w = slotW
        var h = w * 9 / 16
        if h > slotH { h = slotH; w = h * 16 / 9 }
        return list.enumerated().map { i, source in
            let col = CGFloat(i % cols), row = CGFloat(i / cols)
            let rect = CGRect(x: area.minX + col * slotW + (slotW - w) / 2, y: area.minY + row * slotH + (slotH - h) / 2, width: w, height: h)
            return ProgramCell(source: source, rect: rect)
        }
    }

    /// R20.2: a shot may name the owner (`SpeakerDwell.owner`); the owner's camera is not a Zoom feed.
    static func personSource(_ id: UInt32) -> ProgramSource {
        id == SpeakerDwell.owner ? .ownerCamera : .person(id)
    }

    /// R13.2: a source with no picture shows a name card; the Stage always has one.
    static func needsCard(source: ProgramSource, hasPicture: Bool) -> Bool {
        source != .stage && !hasPicture
    }

    // R29.4: there is no meeting source here any more (it was R14.4's "Send to the meeting too").
    // The program only ever feeds the recorder; Zoom gets the plain camera and a separate share.

    /// R12.2: the program always exists; with My stage it is the Stage frame passed through.
    static let recorderSource: DirectorFeed = .program

    /// P2's copy takes Zoom's I420 rows as tightly packed (the SDK header has no
    /// stride accessor). The buffer length is the check: Y of w*h plus two
    /// chroma planes of ceil(w/2)*ceil(h/2). 0 means the SDK reported none.
    static func i420IsTightlyPacked(width: Int, height: Int, bufferLength: Int) -> Bool {
        guard bufferLength > 0 else { return true }
        return bufferLength == width * height + 2 * ((width + 1) / 2) * ((height + 1) / 2)
    }

    /// R13.1: the people with a camera on, those who spoke most recently first
    /// (recent speakers who are not on camera are left out), the rest in their order.
    static func peopleOrder(onCamera: [UInt32], recentSpeakers: [UInt32]) -> [UInt32] {
        let on = Set(onCamera)
        var out: [UInt32] = []
        for id in recentSpeakers where on.contains(id) && !out.contains(id) { out.append(id) }
        for id in onCamera where !out.contains(id) { out.append(id) }
        return out
    }

    /// Whether the people feed (P2) must run: the shot draws a person or the
    /// share, the panel is open (previews), or the backup files are on.
    static func needsPeopleFeed(shot: Shot, panelOpen: Bool, backupOn: Bool) -> Bool {
        if panelOpen || backupOn { return true }
        return shot != .myStage
    }

    // MARK: The layer timeline's shot events (R12.2, R15.1)

    /// Why a `shot` event on the take's layer timeline might be written.
    enum ShotEventCause { case shotChanged, speakerChanged, takeStart }

    /// R12.2: with the default shot, My stage, the timeline is exactly as before the program existed, so
    /// nothing is noted there but a change of shot. Otherwise: a change of shot always; the shown speaker
    /// changing only while the shot is Active speaker (the only shot it moves); a take's start only when the
    /// shot is not My stage (the take then begins on a shot that is worth knowing).
    static func notesShotEvent(_ cause: ShotEventCause, shot: Shot) -> Bool {
        switch cause {
        case .shotChanged: return true
        case .speakerChanged: return shot.followsSpeaker
        case .takeStart: return shot != .myStage
        }
    }

    // MARK: Layers beside the program (R12.2, R15)

    enum LayerRelay: Equatable { case now, afterProgramFrame }

    /// A Stage layer frame goes on to the recorder at once when its tick's picture went on untouched (My
    /// stage: same queue, same order as before). When the picture was drawn on the program's own queue,
    /// the layer waits behind it, so it never reaches the writer before its own MP4 frame.
    static func layerRelay(tickWasDrawn: Bool) -> LayerRelay { tickWasDrawn ? .afterProgramFrame : .now }

    // MARK: Drops in the end-of-take line (R12.3)

    /// The reasons the end-of-take line gives, in plain words, for the counts that are not zero.
    static func dropReasons(busy: Int, programBusy: Int, notReady: Int) -> [String] {
        var why: [String] = []
        if busy > 0 { why.append("\(busy) because the picture arrived faster than it could be handed over") }
        if programBusy > 0 { why.append("\(programBusy) because the program picture was still being drawn") }
        if notReady > 0 { why.append("\(notReady) because the encoder was not ready") }
        return why
    }
}

/// The program's render queue as a rule: one frame is drawn at a time; the newest waits; a newer one
/// than the waiting one replaces it, and the replaced frame is lost (`merged`), never drawn.
struct RenderBacklog: Equatable {
    enum Arrival: Equatable { case render, waitsForNext, replacesWaiting }

    private(set) var isBusy = false
    private var waiting = false
    /// Frames that were never drawn because a newer one took their place.
    private(set) var merged = 0

    mutating func arrive() -> Arrival {
        if !isBusy { isBusy = true; return .render }
        if waiting { merged += 1; return .replacesWaiting }
        waiting = true
        return .waitsForNext
    }

    /// One draw ended. True when a waiting frame needs another pass.
    mutating func finished() -> Bool {
        if waiting { waiting = false; return true }
        isBusy = false
        return false
    }
}

/// Listeners of one shared feed, by token: the feed starts on the first and stops on the last, so two
/// users (the director, the debug probe) never clear each other's callbacks.
struct ListenerBook<Listener> {
    private var entries: [Int: Listener] = [:]
    private var next = 1

    var isEmpty: Bool { entries.isEmpty }
    var values: [Listener] { Array(entries.values) }
    func contains(_ token: Int) -> Bool { entries[token] != nil }

    mutating func add(_ listener: Listener) -> (token: Int, isFirst: Bool) {
        let first = entries.isEmpty
        let token = next
        next += 1
        entries[token] = listener
        return (token, first)
    }

    /// True only when this removal emptied the book (the feed then stops).
    @discardableResult
    mutating func remove(_ token: Int) -> Bool {
        guard entries.removeValue(forKey: token) != nil else { return false }
        return entries.isEmpty
    }

    mutating func removeAll() { entries = [:] }
}

/// R13.3: the shown speaker stays at least `speakerDwell` after being cut to;
/// after that the latest speaker takes over. The owner's voice counts.
struct SpeakerDwell: Equatable {
    /// Stands for the owner's own voice among Zoom user IDs.
    static let owner = UInt32.max

    private(set) var shown: UInt32?
    private var since: TimeInterval = 0

    init() {}

    @discardableResult
    mutating func feed(speaker: UInt32?, at time: TimeInterval) -> UInt32? {
        guard let speaker else { return shown }
        if shown == nil {
            shown = speaker
            since = time
        } else if speaker != shown, time - since >= DirectorRules.speakerDwell {
            shown = speaker
            since = time
        }
        return shown
    }
}

/// R13.4: the cross-fade's mix, 0 (old shot) to 1 (new shot).
enum ShotFade {
    /// R35.4: `duration` is 0.3 s for the speaker's automatic changes and 0.5 s for the Fade button.
    static func mix(cutAt: TimeInterval, now: TimeInterval, fadesOn: Bool, duration: TimeInterval = DirectorRules.fadeSeconds) -> Double {
        guard fadesOn, duration > 0 else { return 1 }
        return min(1, max(0, (now - cutAt) / duration))
    }
}
