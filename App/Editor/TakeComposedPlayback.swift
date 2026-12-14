//
//  TakeComposedPlayback.swift
//  Greenroom
//
//  Watching on the session page (docs/specs/studio-recording.md R64.3): the take's MP4 with the chat and reactions drawn over it
//  until an edit exists (an arrangement saved beside the take in Edit mode); then the player composes from the layers with the
//  program's own drawing, the same composition Edit mode and its exports use. A take whose layers cannot be used keeps the flat
//  copy (R64.4, R64.5).
//
import AVFoundation
import Foundation

enum TakeComposedPlayback {
    /// A player item that composes `take` from its layers, or nil when no edit exists or the layers cannot be used.
    static func item(for take: URL) async -> AVPlayerItem? {
        guard TakeFolder.hasArrangement(take) else { return nil }
        let found = await Task.detached(priority: .userInitiated) { EditorTakeCompose.inspect(take) }.value
        guard TakeComposeRules.watchSource(availability: found.capabilities.availability, arrangement: found.arrangement) == .composed,
              let source = found.source,
              let seconds = try? await AVURLAsset(url: take).load(.duration).seconds, seconds > 0,
              let built = try? await EditComposition.build(urls: [take], pieces: EditComposition.wholeFilePieces(fileDurations: [seconds]),
                                                           program: source),
              let video = FinishedVideo.composedEdit(
                for: built, composer: TakeComposer(source: source, arrangement: found.arrangement), crop: nil, post: nil)
        else { return nil }
        let item = AVPlayerItem(asset: built.composition)
        item.videoComposition = video
        return item
    }
}
