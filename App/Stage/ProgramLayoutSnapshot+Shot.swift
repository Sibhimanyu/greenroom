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
                     look: String? = nil, lookImage: String? = nil) -> ProgramLayoutSnapshot {
        var backgroundKind: String?, backgroundColour: String?
        if case .design(let design) = shot {
            backgroundKind = design.background.kind.rawValue
            backgroundColour = design.background.colour.rawValue
        }
        // Every shot, built-in or designed, records the boxes the program draws (`ShotBoxRules`, R64.1).
        let made = ShotBoxRules.result(shot: shot, sources: sources)
        let boxes = made.boxes, chat = made.chatRegion, reactions = made.reactionsRegion
        return ProgramLayoutSnapshot(shot: shot.label, cameraShape: "\(cameraShape)", chatOn: settings.chatOn,
                                     reactionsOn: settings.reactionsOn, chatRegion: chat.map(LayerRect.init),
                                     reactionsRegion: reactions.map(LayerRect.init), boxes: boxes, look: look, lookImage: lookImage,
                                     backgroundKind: backgroundKind, backgroundColour: backgroundColour)
    }
}
