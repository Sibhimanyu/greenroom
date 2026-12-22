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
                     look: String? = nil, lookImage: String? = nil, cameraArrangement: String? = nil) -> ProgramLayoutSnapshot {
        let backgroundKind: String? = shot.design.background.kind.rawValue
        let backgroundColour: String? = shot.design.background.colour.rawValue
        // Every shot, built-in or designed, records the boxes the program draws (`ShotBoxRules`, R64.1).
        let made = ShotBoxRules.result(shot: shot, sources: sources)
        let boxes = made.boxes, chat = made.chatRegion, reactions = made.reactionsRegion
        let shown = settings.effective(regions: OverlayRegions(chat: chat, reactions: reactions))   // R133, R143
        return ProgramLayoutSnapshot(shot: shot.label, cameraShape: "\(cameraShape)", chatOn: shown.chatOn,
                                     reactionsOn: shown.reactionsOn, chatRegion: chat.map(LayerRect.init),
                                     reactionsRegion: reactions.map(LayerRect.init), boxes: boxes, look: look, lookImage: lookImage,
                                     backgroundKind: backgroundKind, backgroundColour: backgroundColour,
                                     chatPanel: shown.chatPanel ? true : nil, cameraArrangement: cameraArrangement)
    }
}
