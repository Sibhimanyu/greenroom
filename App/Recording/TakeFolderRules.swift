//
//  TakeFolderRules.swift
//  Greenroom
//
//  The pure half of `TakeFolder`, the one owner of a take's files: what a take can and cannot do given what it has
//  (`TakeCapabilities`) and the plain value one read of a take gives (`TakeContents`). The names are `TakeFiles`; the steps a
//  crashed take needs are `TakeRecoveryPlan` (CrashRecoveryRules.swift). Foundation only, plus the value types the sidecars
//  hold; the tests compile this file as it is. `TakeFolder` is the thin runner that touches the disk.
//
//  Spec: studio-recording R64
//

import Foundation

// MARK: What a take can do

enum TakeLayersState: Equatable {
    /// No layers document (a take from before layers, or one that saved none).
    case none
    case ok
    /// Some layer could not be saved or its file is gone.
    case failed
}

struct TakeCapabilities: Equatable {
    var layers: TakeLayersState
    /// The take has a layout timeline (`.layout.json` or `.jsonl`); without one its chat and reactions are in the picture.
    var hasLayoutTimeline: Bool
    var overlaysBurnedIn: Bool
    var availability: TakeComposeAvailability
    /// Cameras a person can move and resize in Edit mode.
    var movableCameras: [ComposePiece]
    var canChangeCamera1Look: Bool
    /// The one calm line for what cannot be edited, nil when nothing is wrong (R64.4).
    var cannotEditLine: String?

    var canMoveCameras: Bool { !movableCameras.isEmpty }

    static func decide(manifest: TakeLayerManifest, timeline: ProgramLayoutTimeline?) -> TakeCapabilities {
        let availability = TakeComposeRules.decide(manifest: manifest, timeline: timeline)
        let plan = availability.plan
        let layers: TakeLayersState
        if manifest.entries.isEmpty && !manifest.meeting.hasFiles { layers = .none }
        else if manifest.entries.contains(where: { $0.status == .failed || $0.status == .missing || $0.status == .short }) { layers = .failed }
        else { layers = .ok }
        return TakeCapabilities(layers: layers, hasLayoutTimeline: timeline != nil,
                                overlaysBurnedIn: timeline?.overlaysBurnedIn ?? true,
                                availability: availability, movableCameras: plan?.movable ?? [],
                                canChangeCamera1Look: plan?.canChangeAnyLook ?? false,
                                cannotEditLine: TakeLayerRules.cannotEditLine(manifest))
    }
}

/// Everything one read of a take gives, as plain values.
struct TakeContents {
    var chat: [ChatLogEntry] = []
    var voices: [VoiceEntry] = []
    var reactions: [ReactionLogEntry] = []
    /// What happened to audience questions during the take (stage-questions Q2); empty for a take without the file.
    var questions: [QuestionLogEvent] = []
    /// The take's one edit document (older files already read into it).
    var edit = TakeEditDocument()
    var removals: TimelineEdits { edit.removals }
    /// Set only when the take can be composed from its layers.
    var arrangement = TakeArrangement()
    var layout: ProgramLayoutTimeline?
    var layersDocument: LayerDocument?
    var capabilities: TakeCapabilities
    /// Set when the take can be composed from its layers.
    var composeSource: TakeComposeSource?
}
