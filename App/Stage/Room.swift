//
//  Room.swift
//  Greenroom
//
//  THE answer to "who is here, who speaks, who shares" (docs/specs/studio-recording.md, R123): one plain value built once per
//  tick from the meeting's roster, the share viewer and my own share status, then read by the director (its tiles and Auto),
//  by the program's configuration and by the program's drawing. Nothing else computes who is in the room.
//
//  Foundation only (with ShotTileRules, DirectorRules, RecordModeRules); the tests compile this file as it is. The Zoom side
//  is `RoomSource`, a few plain values: its adapter lives in App/Zoom (ZoomRoomAdapter.swift), a fake in the tests.
//
import Foundation

struct Room: Equatable {
    var others: [PanelPerson] = []
    var owner = PanelPerson(id: SpeakerDwell.owner, name: "You")
    /// Someone else's share, or the owner's own screen (`SpeakerDwell.owner`). `waiting`: theirs, no picture has arrived yet.
    var share: ShotTileRules.Share?
    /// The people feed's source for someone else's share.
    var shareSourceID: UInt32?
    /// The roster has someone in it (a meeting is up); the people feed subscribes only then.
    var rosterKnown = false
    /// My own screen is on: `ownShareStatus.screenIsChosen` (R114.3), even while someone else's share is the one shown in `share`.
    var ownScreenChosen = false
    var recentSpeakers: [UInt32] = []
    /// Greenroom Rooms: whom the meeting says are muted (or not on its audio). Empty outside a room.
    var muted: Set<UInt32> = []
    /// R141: left out of Everyone boxes, for this meeting only.
    var hidden: Set<UInt32> = []
    /// A room's call (Greenroom Rooms): a guest with the camera off keeps a place in Everyone, as a name.
    var showsCameraOff = false
    /// Greenroom Rooms: how someone with the camera off is drawn, alone or not. Nil outside a room.
    var faces: RoomFaces?
    var corner: Corner = DirectorRules.defaultCorner
    var widthFraction: Double = DirectorRules.defaultWidthFraction
    /// R133: NOT the switches. The meeting has a chat (and reactions), so a scene's Chat box resolves; what
    /// shows is `OverlaySettings.effective(regions:)`.
    var chatOn = false
    var reactionsOn = false

    /// Someone else's share is running.
    var hasRemoteShare: Bool {
        guard let share else { return false }
        return share.sharerID != SpeakerDwell.owner
    }
}

/// The colours a room's camera-off tiles are drawn in, and whose initials are yours.
struct RoomFaces: Equatable {
    var ownerName: String
    var you, guest, ink: FaceTile.Colour
    /// Each guest’s own colour by name, the one their tile has everywhere; `guest` for a name not in it.
    var named: [String: FaceTile.Colour] = [:]
    /// The sand around the tiles and the deeper sand of an empty one (the app hands in its own).
    var ground = RoomFaces.sand
    static let sand = FaceTile.Colour(red: 0.961, green: 0.949, blue: 0.925)
    var deep = FaceTile.Colour(red: 0.910, green: 0.882, blue: 0.835)
    /// The green that says who is talking.
    var talking = FaceTile.Colour(red: 0.373, green: 0.659, blue: 0.235)
}

struct RoomMember: Equatable {
    var id: UInt32
    var name: String
    var videoOn: Bool
    var isMyself: Bool
    var muted = false
}

struct RoomRemoteShare: Equatable {
    var userID: UInt32
    var sourceID: UInt32
}

/// What Zoom says, as plain values.
protocol RoomSource {
    /// Asks Zoom who shares (R28.3), once, before the rest is read.
    func reconcileShare()
    func roomMembers() -> [RoomMember]
    func remoteShare() -> RoomRemoteShare?
}

/// What the app adds to Zoom's answer.
struct RoomFacts: Equatable {
    var mode: SessionMode = .meeting
    /// `ownShareStatus.screenIsChosen` (R114.3), the one answer to "my screen is on".
    var ownScreenChosen = false
    /// The camera setting: on means the box stays, with or without a picture (P2).
    var ownerCameraOn = true
    var overlaySettings = OverlaySettings()
    var recentSpeakers: [UInt32] = []
    var corner: Corner = DirectorRules.defaultCorner
    var widthFraction: Double = DirectorRules.defaultWidthFraction
    /// The program holds a picture of someone else's share (P1).
    var sharePictureArrived = false
    /// R141: the people the owner hid from Everyone boxes.
    var hidden: Set<UInt32> = []
    /// Greenroom Rooms: guests who came in directly, and the screen one of them shares. Empty everywhere else.
    var directGuests: [RoomMember] = []
    var directShare: RoomRemoteShare?
    /// Greenroom Rooms only.
    var faces: RoomFaces?
}

/// What Zoom said at the last tick, kept as plain values: a source that answers from memory, so a setting change can rebuild
/// the Room at once without asking Zoom again.
struct RoomReading: RoomSource, Equatable {
    var members: [RoomMember] = []
    var share: RoomRemoteShare?

    func reconcileShare() {}
    func roomMembers() -> [RoomMember] { members }
    func remoteShare() -> RoomRemoteShare? { share }

    /// Asks Zoom (reconciling the share first). Record mode has nobody else, so nothing is asked (R36.3).
    static func read(_ source: RoomSource, mode: SessionMode) -> RoomReading {
        guard !mode.takesTheRecordPath else { return RoomReading() }
        source.reconcileShare()
        return RoomReading(members: source.roomMembers(), share: source.remoteShare())
    }
}

enum RoomRules {
    static func make(_ source: RoomSource, _ facts: RoomFacts) -> Room {
        let record = facts.mode.takesTheRecordPath
        var room = Room()
        room.recentSpeakers = facts.recentSpeakers
        room.faces = facts.faces
        room.hidden = facts.hidden
        room.ownScreenChosen = facts.ownScreenChosen
        room.corner = facts.corner
        room.widthFraction = facts.widthFraction
        // R115.4, R133: whether there is a meeting chat (a Record take has none), so a tile counts a box only where it shows.
        let overlays = RecordModeRules.overlays(facts.overlaySettings, mode: facts.mode)
        room.chatOn = overlays.available
        room.reactionsOn = overlays.available
        var members: [RoomMember] = []
        var theirs: RoomRemoteShare?
        if !record {   // R36.3: Record mode has nobody else and no one else's share
            source.reconcileShare()
            members = source.roomMembers()
            theirs = source.remoteShare()
        }
        room.rosterKnown = !members.isEmpty || !facts.directGuests.isEmpty
        room.others = (members.filter { !$0.isMyself } + facts.directGuests)
            .map { PanelPerson(id: $0.id, name: $0.name, cameraOn: $0.videoOn) }
        theirs = facts.directShare ?? theirs   // one put up over the call\u{2019}s
        if facts.faces != nil { room.muted = Set(members.filter { $0.muted && !$0.isMyself }.map(\.id)) }
        room.owner = PanelPerson(id: SpeakerDwell.owner, name: members.first(where: \.isMyself)?.name ?? "You", cameraOn: facts.ownerCameraOn)
        if let theirs {
            room.share = ShotTileRules.Share(sharerID: theirs.userID, waiting: !facts.sharePictureArrived)
            room.shareSourceID = theirs.sourceID
        } else if facts.ownScreenChosen {
            room.share = ShotTileRules.Share(sharerID: SpeakerDwell.owner)
        }
        return room
    }
}
