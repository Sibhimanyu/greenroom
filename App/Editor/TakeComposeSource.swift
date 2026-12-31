//
//  TakeComposeSource.swift
//  Greenroom
//
//  What "one drawer" (docs/specs/studio-recording.md R64.3) composes a take from: the layer files with their start offsets, the plan
//  and the layout timeline, and the composition's track for each file. Plain values (Foundation and CoreMedia only), so the
//  composition code that holds them compiles in the tests; the drawing itself is `TakeComposer`.
//
import AVFoundation
import CoreImage
import Foundation


/// A take whose layers can be composed (`TakeComposeRules.decide` said so): the files, with the plan and the timeline.
struct TakeComposeSource {
    struct File {
        /// `TakeLayerKind.rawValue`, or that plus ".mask" for a fallback mask movie; a meeting's `TakeMeetingTrack.key`.
        var key: String
        var url: URL
        /// Seconds from the take's first picture to this file's first frame (added when the layer is laid in).
        var offset: Double
        /// R148: a meeting's picture file. It has few samples (a still picture once a second) and may end a little before
        /// the take: its last picture is held to the end.
        var holdsLastPicture = false
        /// R148: nobody put this picture on air, so a file that cannot be read is left out instead of stopping the video.
        var optional = false
    }

    var take: URL
    var folder: URL
    var plan: TakeComposePlan
    var timeline: ProgramLayoutTimeline
    /// `layers.json`: where the screen sits in its file at each moment (`plateRect`).
    var document: LayerDocument
    /// What was removed from the video (R63.4): left out of the chat and reactions drawn.
    var removed: TimelineEdits
    /// The files in the order their tracks are made.
    var files: [File]

    init(take: URL, plan: TakeComposePlan, timeline: ProgramLayoutTimeline, document: LayerDocument, removed: TimelineEdits) {
        self.take = take
        self.folder = LayerStore.folder(for: take)
        self.plan = plan
        self.timeline = timeline
        self.document = document
        self.removed = removed
        var list: [File] = []
        for entry in plan.entries {
            list.append(File(key: entry.kind.rawValue, url: folder.appendingPathComponent(entry.file), offset: entry.startOffset))
            if let mask = entry.maskFile {
                list.append(File(key: entry.kind.rawValue + ".mask", url: folder.appendingPathComponent(mask), offset: entry.startOffset))
            }
        }
        for entry in plan.spare {
            list.append(File(key: entry.kind.rawValue, url: folder.appendingPathComponent(entry.file), offset: entry.startOffset,
                             optional: true))
            if let mask = entry.maskFile {
                list.append(File(key: entry.kind.rawValue + ".mask", url: folder.appendingPathComponent(mask),
                                 offset: entry.startOffset, optional: true))
            }
        }
        for picture in (plan.share.map { [$0] } ?? []) + plan.people {
            list.append(File(key: picture.key, url: folder.appendingPathComponent(picture.file), offset: picture.startOffset,
                             holdsLastPicture: true, optional: !picture.onAir))
        }
        self.files = list
    }
}

/// The composition's track for each file of a `TakeComposeSource`, by `File.key`.
struct TakeTrackIDs {
    var ids: [String: CMPersistentTrackID]
    var source: TakeComposeSource

    var all: [CMPersistentTrackID] { Array(ids.values) }

    /// The tracks a frame has to decode: all of them but the mask movies the picture does not use, and but the meeting's
    /// pictures that are not among `pictures` (`TakeComposeRules.requiredKeys`).
    func required(wantedMasks: Set<ComposePiece>, pictures: Set<String> = []) -> [CMPersistentTrackID] {
        let spare = Set(source.plan.spare.flatMap { [$0.kind.rawValue, $0.kind.rawValue + ".mask"] })
        return TakeComposeRules.requiredKeys(Array(ids.keys), wantedMasks: wantedMasks, pictures: pictures, onRequest: spare)
            .compactMap { ids[$0] }
    }
}

/// What the compositor needs from the drawer: one finished picture, in the program's 1920 x 1080 space, for a take's time.
protocol TakeFrameDrawing: AnyObject {
    /// The tracks of `ids` this drawer reads (the others are not decoded).
    func requiredTracks(_ ids: TakeTrackIDs) -> [CMPersistentTrackID]
    /// The recording times at which the tracks to decode may change. Empty: one set for the whole take.
    var trackChanges: [Double] { get }
    /// The tracks read by the frames between two recording times.
    func requiredTracks(_ ids: TakeTrackIDs, from: Double, to: Double) -> [CMPersistentTrackID]
    func drawFrame(from request: AVAsynchronousVideoCompositionRequest, ids: TakeTrackIDs, at t: Double) -> CIImage
}

extension TakeFrameDrawing {
    func requiredTracks(_ ids: TakeTrackIDs) -> [CMPersistentTrackID] { ids.all }
    var trackChanges: [Double] { [] }
    func requiredTracks(_ ids: TakeTrackIDs, from: Double, to: Double) -> [CMPersistentTrackID] { requiredTracks(ids) }
}
