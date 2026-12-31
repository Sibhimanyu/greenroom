//
//  ProgramLayoutSnapshot+Shot.swift
//  Greenroom
//
//  Makes the layout snapshot of the take's layout timeline (docs/specs/studio-recording.md R63.6, R64.1) from what the program is
//  drawing: the shot resolved against the sources, the overlay style and the camera shape. The format is
//  `App/Recording/ProgramLayoutTimeline.swift`.
//
import Foundation

extension ProgramLayoutSnapshot {
    static func make(shot: Shot, sources: DirectorSources, settings: OverlaySettings, cameraShape: RecordingCameraShape,
                     look: String? = nil, lookImage: String? = nil, cameraArrangement: String? = nil,
                     drawn: ResolvedShot? = nil) -> ProgramLayoutSnapshot {
        let backgroundKind: String? = shot.design.background.kind.rawValue
        let backgroundColour: String? = shot.design.background.colour.rawValue
        // Every shot, built-in or designed, records the boxes the program draws (`ShotBoxRules`, R64.1).
        let made = ShotBoxRules.result(shot: shot, sources: sources, drawn: drawn)
        let boxes = made.boxes, chat = made.chatRegion, reactions = made.reactionsRegion
        let shown = settings.effective(regions: OverlayRegions(chat: chat, reactions: reactions, chatSeeThrough: made.chatSeeThrough))
        // R149.10: `chatLook` and `reactionMotion` are what a reader goes by. `chatOn` for a see-through box is for an older
        // build, which then shows the comments inside the box.
        return ProgramLayoutSnapshot(shot: shot.label, cameraShape: "\(cameraShape)", chatOn: shown.chatLook == .seeThrough,
                                     reactionsOn: shown.reactionsOn, chatRegion: chat.map(LayerRect.init),
                                     reactionsRegion: reactions.map(LayerRect.init), boxes: boxes, look: look, lookImage: lookImage,
                                     backgroundKind: backgroundKind, backgroundColour: backgroundColour,
                                     chatPanel: shown.chatPanel ? true : nil, cameraArrangement: cameraArrangement,
                                     chatLook: shown.chatLook?.rawValue, reactionMotion: ProgramLayoutSnapshot.risingMotion,
                                     faces: recorded(sources.faces), roomLook: sources.look.map {
                                         // A take keeps the colour its layout had behind it.
                                         var look = $0
                                         look.ground = drawn?.ground ?? look.ground
                                         return recorded(look)
                                     })
    }

    private static func parts(_ c: FaceTile.Colour) -> [Double] { [c.red, c.green, c.blue] }

    private static func colour(_ parts: [Double]) -> FaceTile.Colour? {
        parts.count == 3 ? FaceTile.Colour(red: parts[0], green: parts[1], blue: parts[2]) : nil
    }

    private static func recorded(_ look: RoomLook) -> Room {
        Room(ground: parts(look.ground), deep: parts(look.deep), ink: parts(look.ink), owner: look.owner)
    }

    /// The recorded room look as the drawing takes it.
    var lookTaken: RoomLook? {
        guard let roomLook, let ground = Self.colour(roomLook.ground), let deep = Self.colour(roomLook.deep),
              let ink = Self.colour(roomLook.ink) else { return nil }
        return RoomLook(ground: ground, deep: deep, ink: ink, owner: roomLook.owner)
    }

    private static func recorded(_ faces: [UInt32: FaceTile]) -> [String: Face]? {
        guard !faces.isEmpty else { return nil }
        return Dictionary(uniqueKeysWithValues: faces.map {
            ("\($0.key)", Face(initials: $0.value.initials, colour: parts($0.value.colour), ink: parts($0.value.ink)))
        })
    }

    /// The recorded tiles as the drawing takes them.
    var faceTiles: [UInt32: FaceTile] {
        return Dictionary(uniqueKeysWithValues: (faces ?? [:]).compactMap { key, face in
            guard let id = UInt32(key), let fill = Self.colour(face.colour), let ink = Self.colour(face.ink) else { return nil }
            return (id, FaceTile(initials: face.initials, colour: fill, ink: ink))
        })
    }
}
