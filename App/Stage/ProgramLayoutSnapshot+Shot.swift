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
    static func make(shot: Shot, sources: DirectorSources, settings: OverlaySettings, cameraShape: RecordingCameraShape) -> ProgramLayoutSnapshot {
        var boxes: [Box] = []
        var chat: CGRect?, reactions: CGRect?
        if case .design(let design) = shot {
            let resolved = ShotDesignRules.resolve(design, sources)
            boxes = resolved.boxes.map {
                Box(role: $0.role.rawValue, sources: $0.sources.map { "\($0)" }, rect: LayerRect($0.rect), radius: $0.radius,
                    border: $0.border, fit: $0.fit.rawValue, nameChip: $0.nameChip)
            }
            let regions = ShotDesignRules.overlayRegions(shot, sources)
            chat = regions.chat; reactions = regions.reactions
        }
        return ProgramLayoutSnapshot(shot: shot.label, cameraShape: "\(cameraShape)", chatOn: settings.chatOn,
                                     reactionsOn: settings.reactionsOn, chatRegion: chat.map(LayerRect.init),
                                     reactionsRegion: reactions.map(LayerRect.init), boxes: boxes)
    }
}
