// Ported from Recorditor (ZRecorditor @7210322, native/MacRecorder/Editor/VideoExporter.swift).
import AVFoundation
import CoreImage
import Foundation

struct ExportRecipe {
    struct OverlayAudio {
        let url: URL
        let volume: Float
        /// Where the audio begins on the exported timeline, seconds.
        let start: Double
        /// The part of the audio FILE to use, seconds.
        let clipStart: Double
        let clipEnd: Double
        /// Repeat the clip until the video ends.
        let loops: Bool
        /// Gentle fade-in/out at the edges of the placed audio.
        let fades: Bool
        /// When someone is talking, on the exported timeline: the music sits at `talkingVolume` then.
        var talking: [ClosedRange<Double>] = []
        var talkingVolume: Float = 0
    }

    /// A stretch of the EDITED timeline retimed: >1 speeds up, <1 slows down.
    typealias SpeedRange = EditSpeedRange

    /// The original (first) and every joined clip, by segment index.
    let segmentURLs: [URL]
    /// What is kept, in order, across all of them (trims and cuts applied).
    let pieces: [EditSequence.Piece]
    let cropRectNormalized: CGRect?
    var overlayAudio: OverlayAudio?
    var speedRanges: [SpeedRange] = []
    /// Separate voices (Spec: editor-voice-tracks R3, R6): the take's voice files and
    /// one volume each, in the same order. Empty = the original's own sound.
    var voiceURLs: [URL] = []
    /// R122: the voices play beside the recording's own sound instead of replacing it.
    var voicesBesideRecordingSound = false
    var voiceVolumes: [Float] = []
    /// Several microphones: the recording's own sound as a volume (0 when another track is Main).
    var recordingVolume: Float = 1
    /// Visual effects, all times on the FINAL exported timeline.
    var effects: EditedEffects?
    /// R64.3: the take composed from its layers with the program's own drawing ("Edit from layers"), and the arrangement
    /// (whole-take boxes and look, with the timed edits) laid over its layout.
    var program: TakeComposeSource?
    var arrangement = TakeArrangement()
    /// EX7: the comments and reactions taken out of this edit (a version's own). Nil: as the take's draft says today.
    var removals: TimelineEdits?
    /// Greenroom Rooms: the same for a joined recording, by its file. None: as its own draft says today.
    var joinedRemovals: [URL: TimelineEdits] = [:]

    /// Every file the render reads. None of them may be written over (EX3).
    var inputURLs: [URL] {
        segmentURLs + voiceURLs + (overlayAudio.map { [$0.url] } ?? []) + (program?.files.map(\.url) ?? [])
    }

    /// A crop, or any clip after the first, needs a transform composition.
    var needsTransformComposition: Bool {
        cropRectNormalized != nil || pieces.contains { $0.segmentIndex != 0 }
    }
}

enum VideoExporter {

    typealias ExportError = FastExportEngine.ExportError

    /// `maxHeight` brings the picture's shorter side down to that many pixels in the file that is written (nil keeps
    /// the recorded size); `hevc` picks the codec (docs/specs/editor-redesign.md R53).
    ///
    /// The file is made beside the destination and swapped in only when complete (`SafeOutput`): a failure or a cancel
    /// (`CancellationError`) leaves `outputURL` as it was. An `outputURL` the recipe reads from, or one of `protecting`, is
    /// refused. `timeMap` is written beside the video once it is in place; without one, an older map there is removed.
    static func export(recipe: ExportRecipe, to outputURL: URL,
                       hevc: Bool, maxHeight: Int?, fileType: AVFileType,
                       protecting: [URL] = [], timeMap: TimeMap? = nil,
                       onProgress: @escaping (Double) -> Void) async throws {
        try await SafeOutput.write(to: outputURL, inputs: recipe.inputURLs + protecting,
                                   sidecar: timeMap.flatMap(TimeMapRules.encode),
                                   sidecarURL: TimeMapRules.sidecarURL(forVideo: outputURL)) { temporary in
            try await render(recipe: recipe, to: temporary, hevc: hevc, maxHeight: maxHeight, fileType: fileType,
                             onProgress: onProgress)
        }
        onProgress(1.0)
    }

    private static func render(recipe: ExportRecipe, to outputURL: URL,
                               hevc: Bool, maxHeight: Int?, fileType: AVFileType,
                               onProgress: @escaping (Double) -> Void) async throws {
        let effects = (recipe.effects?.isEmpty ?? true) ? nil : recipe.effects
        let (built, videoComposition) = try await buildComposition(recipe: recipe)
        let composition = built.composition
        let audioMix = try await audioMix(recipe: recipe, built: built)
        try Task.checkCancellation()

        // Everything renders through the hardware reader→writer engine now —
        // AVAssetExportSession (software, ~1x realtime, 3x the size) is gone.
        // Spectral pitch correction is expensive; only speed changes need it.
        let audioPitch: AVAudioTimePitchAlgorithm =
            recipe.speedRanges.isEmpty ? .timeDomain : .spectral
        let needsTransformComposition = recipe.needsTransformComposition
        // R63.6: the take's chat and reactions (each take's own, minus what was removed) are drawn in by `FinishedVideo`, the one
        // function the Edit preview uses too. A take from before R63.6 has none to draw. A composed take draws them in its composer.
        // Its joined clips still draw their own (EX8).
        let overlays = FinishedVideo.overlays(forEditOf: recipe.segmentURLs, pieces: recipe.pieces, speed: recipe.speedRanges,
                                              removals: recipe.removals, joined: recipe.joinedRemovals)

        // R64.3: the take drawn by the program's own drawing from its layers, the chat and reactions included; ONE pass.
        if built.programTracks != nil {
            guard let drawn = FinishedVideo.composedEdit(
                for: built, composer: TakeComposer(source: built.programTracks!.source, arrangement: recipe.arrangement),
                crop: recipe.cropRectNormalized,
                post: effects.map { EffectsRenderer.postStep(effects: $0, size: videoComposition.renderSize) },
                overlays: overlays)
            else { throw ExportError.nothingToExport }
            try await FastExportEngine.render(asset: composition, videoComposition: drawn, audioMix: audioMix,
                                              audioPitch: audioPitch, to: outputURL, fileType: fileType, hevc: hevc,
                                              maxHeight: maxHeight, onProgress: onProgress)
            return
        }

        // Chat or reactions to draw: ONE pass through `FinishedVideo`'s composition, which fits each clip, crops, draws the overlays
        // on each clip's own picture and then the effects, so a crop or a joined take keeps its overlays (and needs no second pass).
        if let overlays, let first = built.infos.first {
            let geometry = EditComposition.geometry(canvas: first.size, crop: recipe.cropRectNormalized)
            let drawn = FinishedVideo.editComposition(
                for: composition, geometry: geometry, infos: built.infos, placements: built.placements, overlays: overlays,
                post: effects.map { EffectsRenderer.postStep(effects: $0, size: geometry.renderSize) })
            try await FastExportEngine.render(asset: composition, videoComposition: drawn, audioMix: audioMix,
                                              audioPitch: audioPitch, to: outputURL, fileType: fileType, hevc: hevc,
                                              maxHeight: maxHeight, onProgress: onProgress)
            return
        }

        // Single pass: the effects handler composition, or the transform composition (crop, merge, and plain cuts
        // too). The joined-up track is never read on its own: that read can hang for good in AVFoundation
        // (`copyNextSampleBuffer`).
        if !needsTransformComposition || effects == nil {
            let renderComposition: AVVideoComposition
            if !needsTransformComposition, effects != nil {
                renderComposition = EffectsRenderer.handlerComposition(for: composition, effects: effects,
                                                                       size: videoComposition.renderSize)
            } else {
                // Plain cuts keep the recording's own frames and colours.
                if !needsTransformComposition, let source = recipe.segmentURLs.first,
                   let joined = composition.tracks(withMediaType: .video).first {
                    await matchSource(videoComposition, to: source, track: joined.trackID)
                }
                renderComposition = videoComposition
            }
            try await FastExportEngine.render(asset: composition,
                                              videoComposition: renderComposition,
                                              audioMix: audioMix,
                                              audioPitch: audioPitch,
                                              to: outputURL,
                                              fileType: fileType,
                                              hevc: hevc,
                                              maxHeight: maxHeight,
                                              onProgress: onProgress)
            return
        }

        // Crop/merge AND effects: two hardware passes — the effects handler
        // draws in final-frame space, so the transform must land first.
        let editedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("recorditor-edit-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: editedURL) }
        try await FastExportEngine.render(asset: composition,
                                          videoComposition: videoComposition,
                                          audioMix: audioMix,
                                          audioPitch: audioPitch,
                                          to: editedURL,
                                          fileType: .mp4,
                                          hevc: hevc,
                                          onProgress: { onProgress($0 * 0.6) })
        try await EffectsRenderer.render(input: editedURL, output: outputURL,
                                         effects: effects!, hevc: hevc, maxHeight: maxHeight,
                                         fileType: fileType) { fraction in
            onProgress(0.6 + fraction * 0.4)
        }
    }

    /// The composition takes its frame times from the joined-up track (so no frame is dropped or added, however uneven
    /// the recording) and, where the recording says them, its colours.
    private static func matchSource(_ composition: AVMutableVideoComposition, to url: URL, track joined: CMPersistentTrackID) async {
        composition.sourceTrackIDForFrameTiming = joined
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let formats = try? await track.load(.formatDescriptions)
        else { return }
        func said(_ key: CFString) -> String? {
            formats.first.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: key) as? String }
        }
        if let primaries = said(kCMFormatDescriptionExtension_ColorPrimaries),
           let transfer = said(kCMFormatDescriptionExtension_TransferFunction),
           let matrix = said(kCMFormatDescriptionExtension_YCbCrMatrix) {
            composition.colorPrimaries = primaries
            composition.colorTransferFunction = transfer
            composition.colorYCbCrMatrix = matrix
        }
    }

    /// The whole audio mix: the voices' balance (from `EditComposition`, the
    /// same function the preview uses) and the optional background music.
    static func audioMix(recipe: ExportRecipe, built: EditComposition.Built) async throws -> AVAudioMix? {
        let overlay = try await overlayParameters(recipe: recipe, composition: built.composition)
        return EditComposition.audioMix(for: built, volumes: recipe.voiceVolumes, recordingVolume: recipe.recordingVolume,
                                        extra: overlay.map { [$0] } ?? [])
    }

    /// Adds the optional background-audio file over the whole edited video
    /// (trimmed to the video's length) and returns its volume and fades.
    private static func overlayParameters(recipe: ExportRecipe,
                                          composition: AVMutableComposition) async throws -> AVMutableAudioMixInputParameters? {
        guard let overlay = recipe.overlayAudio else { return nil }
        let asset = AVURLAsset(url: overlay.url)
        guard let sourceTrack = try await asset.loadTracks(withMediaType: .audio).first,
              let overlayTrack = composition.addMutableTrack(withMediaType: .audio,
                                                             preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        let audioDuration = try await asset.load(.duration)
        let clipStart = CMTime(seconds: max(0, overlay.clipStart), preferredTimescale: 600)
        let clipEnd = min(CMTime(seconds: overlay.clipEnd, preferredTimescale: 600), audioDuration)
        let clipLength = clipEnd - clipStart
        guard clipLength.seconds > 0.05 else { return nil }
        var cursor = CMTime(seconds: max(0, overlay.start), preferredTimescale: 600)
        guard (composition.duration - cursor).seconds > 0.05 else { return nil }
        repeat {
            let available = composition.duration - cursor
            let insertLength = min(clipLength, available)
            guard insertLength.seconds > 0.05 else { break }
            try overlayTrack.insertTimeRange(CMTimeRange(start: clipStart, duration: insertLength),
                                             of: sourceTrack, at: cursor)
            cursor = cursor + insertLength
        } while overlay.loops && cursor < composition.duration
        let parameters = AVMutableAudioMixInputParameters(track: overlayTrack)
        parameters.setVolume(overlay.volume, at: .zero)
        let overlayStart = max(0, overlay.start)
        let overlayEnd = min(cursor, composition.duration).seconds
        for ramp in MusicLevels.ramps(from: overlayStart, to: overlayEnd, volume: overlay.volume, fades: overlay.fades,
                                      talking: overlay.talking, talkingVolume: overlay.talkingVolume) {
            let start = CMTime(seconds: ramp.start, preferredTimescale: 6000)
            parameters.setVolumeRamp(fromStartVolume: ramp.from, toEndVolume: ramp.to,
                                     timeRange: CMTimeRange(start: start,
                                                            end: CMTime(seconds: ramp.end, preferredTimescale: 6000)))
        }
        return parameters
    }

    /// The whole edit as one composition (kept pieces of every segment, speed
    /// baked in) and the layer-instruction composition that places each clip.
    private static func buildComposition(recipe: ExportRecipe) async throws
        -> (EditComposition.Built, AVMutableVideoComposition) {
        let built = try await EditComposition.build(urls: recipe.segmentURLs, pieces: recipe.pieces,
                                                    speed: recipe.speedRanges, voices: recipe.voiceURLs, voicesBesideRecordingSound: recipe.voicesBesideRecordingSound,
                                                    program: recipe.program)
        guard let videoComposition = EditComposition.videoComposition(for: built,
                                                                      crop: recipe.cropRectNormalized)
        else { throw ExportError.nothingToExport }
        return (built, videoComposition)
    }
}

// MARK: - Music under the talking

/// The music's volume over time as ramps that follow on from one another and never overlap (AVFoundation raises on
/// an overlap): faded in and out at its ends, and down while someone talks.
enum MusicLevels {
    struct Ramp: Equatable {
        var start, end: Double
        var from, to: Float
    }

    static let down = 0.25
    static let up = 0.6

    static func ramps(from start: Double, to end: Double, volume: Float, fades: Bool,
                      talking: [ClosedRange<Double>], talkingVolume: Float) -> [Ramp] {
        let placed = end - start
        guard placed > 0.05 else { return [] }
        // Fades never eat more than a third of the placed audio each.
        let fade = fades && placed > 0.6 ? min(1.5, placed / 3) : 0
        // A short breath does not bring the music up.
        var spoken: [ClosedRange<Double>] = []
        for range in talking.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = spoken.last, range.lowerBound - last.upperBound < down + up + 0.4 {
                spoken[spoken.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                spoken.append(range)
            }
        }
        func level(_ t: Double) -> Float {
            var quiet = 0.0   // 0: full, 1: under the talking
            for range in spoken {
                if t < range.lowerBound { quiet = max(quiet, 1 - (range.lowerBound - t) / down) }
                else if t > range.upperBound { quiet = max(quiet, 1 - (t - range.upperBound) / up) }
                else { quiet = 1 }
            }
            var v = volume + (min(talkingVolume, volume) - volume) * Float(max(0, min(1, quiet)))
            if fade > 0 { v *= Float(max(0, min(1, min(t - start, end - t) / fade))) }
            return v
        }
        var points = [start, end]
        if fade > 0 { points += [start + fade, end - fade] }
        for range in spoken {
            points += [range.lowerBound - down, range.lowerBound, range.upperBound, range.upperBound + up]
        }
        let times = points.filter { $0 >= start && $0 <= end }.sorted()
            .reduce(into: [Double]()) { out, t in if out.last.map({ t - $0 > 0.01 }) ?? true { out.append(t) } }
        return zip(times, times.dropFirst()).compactMap { a, b in
            let from = level(a), to = level(b)
            return from == volume && to == volume ? nil : Ramp(start: a, end: b, from: from, to: to)
        }
    }
}

// MARK: - Export options

/// How big the saved picture is: the Save sheet's "Format and size" choices (the "For" choice sets them together).
enum ExportQuality: String, CaseIterable, Identifiable {
    case original = "Recorded size"
    case fullHD = "1080p"
    case hd = "720p"

    var id: String { rawValue }

    /// The shorter side is brought down to this many pixels; never up. nil keeps the recorded size.
    var maxHeight: Int? {
        switch self {
        case .original: nil
        case .fullHD: 1080
        case .hd: 720
        }
    }

    static func matching(maxHeight: Int?) -> ExportQuality {
        allCases.first { $0.maxHeight == maxHeight } ?? .original
    }
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case mp4 = "MP4 (H.264)"
    case mp4HEVC = "MP4 (HEVC, smaller)"
    case mov = "MOV"

    var id: String { rawValue }
    var isHEVC: Bool { self == .mp4HEVC }
    var fileType: AVFileType { self == .mov ? .mov : .mp4 }
    var fileExtension: String { self == .mov ? "mov" : "mp4" }
}
