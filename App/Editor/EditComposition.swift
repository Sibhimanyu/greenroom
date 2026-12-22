import AVFoundation
import CoreImage
import Foundation

/// The edit as ONE AVMutableComposition: the kept pieces of the original and
/// of every joined clip, picture and sound, in order. The exporter and the
/// preview player both build it here, so they cannot drift apart.
///
/// Geometry: the render canvas is the FIRST segment's size. Every later clip
/// is scaled to fit and centred on it (each clip's own preferredTransform
/// honoured), and the one crop then applies to the whole sequence.
enum EditComposition {

    enum BuildError: LocalizedError {
        case noVideoTrack(String)
        case nothingToExport
        case sessionFailed

        var errorDescription: String? {
            switch self {
            case .noVideoTrack(let name): return "\(name) has no video track."
            case .nothingToExport: return "Everything is cut away. There is nothing to export."
            case .sessionFailed: return "Could not create the export session."
            }
        }
    }

    /// What one segment's file looks like once its own orientation is applied.
    struct SegmentInfo: Sendable {
        let url: URL
        let size: CGSize
        let transform: CGAffineTransform
    }

    /// Which segment is on screen over a stretch of the composition's time.
    struct Placement: Sendable {
        let start: Double
        let end: Double
        let segmentIndex: Int
    }

    struct Built {
        let composition: AVMutableComposition
        let infos: [SegmentInfo]
        let placements: [Placement]
        /// One composition track per voice file given to `build`, in that order
        /// (empty unless separate voices are on). Spec: editor-voice-tracks R3.1.
        var voiceTracks: [AVMutableCompositionTrack] = []
        /// The take's own mixed sound track, when it plays (not replaced by separate voices). Several microphones: its volume
        /// is turned down when another track is made Main (docs/specs/multiple-mics.md E4).
        var recordingAudio: AVMutableCompositionTrack?
        /// The take's layer tracks for the program's own drawing, when `build` was given a `TakeComposeSource` (R64.3).
        var programTracks: TakeTrackIDs?
        /// Composition time to recording time for the take's layers (Spec: editor-layers R4).
        var layerMap: LayerTimeMap?

        /// The segment on screen at composition time `t`.
        func segmentIndex(at t: Double) -> Int {
            Self.segmentIndex(at: t, in: placements)
        }

        static func segmentIndex(at t: Double, in placements: [Placement]) -> Int {
            for placement in placements where t < placement.end { return placement.segmentIndex }
            return placements.last?.segmentIndex ?? 0
        }
    }

    /// The canvas, the crop's pixel origin and the render size, all even.
    struct Geometry: Sendable {
        let canvas: CGSize
        let cropOrigin: CGPoint
        let renderSize: CGSize
        var isValid: Bool { renderSize.width >= 16 && renderSize.height >= 16 }
    }

    static func geometry(canvas: CGSize, crop: CGRect?) -> Geometry {
        var origin = CGPoint.zero
        var size = canvas
        if let crop {
            origin = CGPoint(x: (crop.origin.x * canvas.width).rounded(),
                             y: (crop.origin.y * canvas.height).rounded())
            size = CGSize(width: (crop.width * canvas.width).rounded(),
                          height: (crop.height * canvas.height).rounded())
        }
        size.width -= size.width.truncatingRemainder(dividingBy: 2)
        size.height -= size.height.truncatingRemainder(dividingBy: 2)
        return Geometry(canvas: canvas, cropOrigin: origin, renderSize: size)
    }

    /// Pieces that play every file whole, end to end: the preview's item, whose
    /// time IS the timeline's time. `fileDurations[i]` is segment i's length.
    static func wholeFilePieces(fileDurations: [Double]) -> [EditSequence.Piece] {
        var offset = 0.0
        var pieces: [EditSequence.Piece] = []
        for (index, length) in fileDurations.enumerated() {
            if length > 0 {
                pieces.append(.init(segmentIndex: index, timelineStart: offset,
                                    timelineEnd: offset + length, srcStart: 0, srcEnd: length))
            }
            offset += length
        }
        return pieces
    }

    /// Builds the tracks. `pieces` index into `urls`; `speed` is on the edited
    /// domain (what the pieces add up to) and is baked in with scaleTimeRange.
    ///
    /// `voices` (Spec: editor-voice-tracks R3.1): the voice files of the FIRST
    /// url's take. When given, each becomes its own audio track and the first
    /// url's own audio is left out; joined clips keep their own sound on one
    /// extra track. Every kept piece of the first url is inserted into every
    /// voice track at the same place as its picture, read from the same source
    /// range moved by the video's start time (R3.2, R4).
    ///
    /// `program` (Spec: studio-recording R64.3, editor-layers "One engine"): the take's layer files (screen, cameras, fallback
    /// masks). Each kept piece of the FIRST url goes into each file's track at the same place and from the same source range
    /// moved by the MP4's first picture time (and the file's own start offset), exactly as the voices do.
    static func build(urls: [URL], pieces: [EditSequence.Piece],
                      speed: [EditSpeedRange] = [], voices: [URL] = [], voicesBesideRecordingSound: Bool = false,
                      program: TakeComposeSource? = nil) async throws -> Built {
        guard !pieces.isEmpty, !urls.isEmpty else { throw BuildError.nothingToExport }

        struct Loaded {
            let asset: AVURLAsset
            let video: AVAssetTrack
            let audio: AVAssetTrack?
            let duration: CMTime
            let info: SegmentInfo
        }
        var loaded: [Int: Loaded] = [:]
        var byURL: [URL: Loaded] = [:]
        func load(_ index: Int) async throws -> Loaded {
            if let existing = loaded[index] { return existing }
            let url = urls[index]
            if let known = byURL[url] {
                loaded[index] = known
                return known
            }
            let asset = AVURLAsset(url: url)
            guard let video = try await asset.loadTracks(withMediaType: .video).first else {
                throw BuildError.noVideoTrack(url.lastPathComponent)
            }
            let audio = try await asset.loadTracks(withMediaType: .audio).first
            let duration = try await asset.load(.duration)
            let (natural, transform) = try await video.load(.naturalSize, .preferredTransform)
            let oriented = natural.applying(transform)
            let info = SegmentInfo(url: url,
                                   size: CGSize(width: abs(oriented.width), height: abs(oriented.height)),
                                   transform: transform)
            let result = Loaded(asset: asset, video: video, audio: audio, duration: duration, info: info)
            loaded[index] = result
            byURL[url] = result
            return result
        }

        // The first segment sets the canvas even when none of it is kept.
        _ = try await load(0)
        for piece in pieces { _ = try await load(piece.segmentIndex) }

        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(withMediaType: .video,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw BuildError.sessionFailed }
        // No sound track at all when none of the kept files has any; a file
        // without sound among files with sound gets silence.
        var hasSound = false
        // R122: voices that were never in the recording's mix (the phone's microphone) play BESIDE its own sound.
        let separate = !voices.isEmpty && !voicesBesideRecordingSound
        for piece in pieces where !(separate && piece.segmentIndex == 0) {
            if try await load(piece.segmentIndex).audio != nil { hasSound = true }
        }
        let compAudio = hasSound
            ? composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            : nil

        // The voices: one track each, plus their length (R4.3) and where the
        // video really starts on the MP4's timeline (R4.1).
        // The asset stays here: a track does not keep its asset alive.
        struct Voice { let asset: AVURLAsset; let source: AVAssetTrack?; let duration: Double; let track: AVMutableCompositionTrack }
        var voiceTracks: [Voice] = []
        for url in voices {
            guard let track = composition.addMutableTrack(withMediaType: .audio,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw BuildError.sessionFailed }
            let asset = AVURLAsset(url: url)
            let source = try? await asset.loadTracks(withMediaType: .audio).first
            let length = (try? await asset.load(.duration).seconds) ?? 0
            voiceTracks.append(Voice(asset: asset, source: source, duration: length, track: track))
        }
        // The layers (and a meeting's picture files), each with its asset kept alive here (R3.1).
        struct LayerFile { let asset: AVURLAsset; let source: AVAssetTrack; let duration: Double; let track: AVMutableCompositionTrack
                           var offset = 0.0; var holds = false }
        var layerFiles: [LayerFile] = []
        var programIDs: [String: CMPersistentTrackID] = [:]
        if let program {
            // R64.3: each layer file of the take (screen, cameras, fallback masks), its own start offset kept.
            for file in program.files {
                let asset = AVURLAsset(url: file.url)
                let found = try? await asset.loadTracks(withMediaType: .video).first
                if found == nil, file.optional { continue }
                guard let source = found,
                      let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw BuildError.noVideoTrack(file.url.lastPathComponent) }
                let length = (try? await asset.load(.duration).seconds) ?? 0
                layerFiles.append(LayerFile(asset: asset, source: source, duration: length, track: track, offset: file.offset,
                                            holds: file.holdsLastPicture))
                programIDs[file.key] = track.trackID
            }
        }
        let videoStart: Double = (!voices.isEmpty || program != nil) ? await firstVideoTime(of: try await load(0).video) : 0
        var layerPieces: [LayerTimeMap.Piece] = []

        var cursor = CMTime.zero
        var editedStarts: [Double] = []
        var editedLengths: [Double] = []
        var editedCursor = 0.0
        for piece in pieces {
            let source = try await load(piece.segmentIndex)
            let start = CMTime(seconds: max(0, piece.srcStart), preferredTimescale: 600)
            let wanted = CMTime(seconds: max(0.05, piece.srcEnd - piece.srcStart), preferredTimescale: 600)
            let available = CMTimeSubtract(source.duration, start)
            guard available.seconds > 0.01 else { continue }
            let range = CMTimeRange(start: start, duration: CMTimeMinimum(wanted, available))
            try compVideo.insertTimeRange(range, of: source.video, at: cursor)
            for voice in voiceTracks where piece.segmentIndex == 0 {
                guard let src = voice.source,
                      let plan = VoiceAlignment.plan(pieceStart: range.start.seconds,
                                                     pieceDuration: range.duration.seconds,
                                                     videoStart: videoStart, voiceDuration: voice.duration)
                else { continue }
                let at = CMTimeAdd(cursor, CMTime(seconds: plan.lead, preferredTimescale: 48_000))
                let part = CMTimeRange(start: CMTime(seconds: plan.sourceStart, preferredTimescale: 48_000),
                                       duration: CMTime(seconds: plan.duration, preferredTimescale: 48_000))
                try voice.track.insertTimeRange(part, of: src, at: at)
            }
            if piece.segmentIndex == 0, !layerFiles.isEmpty {
                layerPieces.append(.init(editedStart: editedCursor, length: range.duration.seconds, sourceStart: range.start.seconds))
                for file in layerFiles {
                    let plan = VoiceAlignment.plan(pieceStart: range.start.seconds, pieceDuration: range.duration.seconds,
                                                   videoStart: videoStart + file.offset, voiceDuration: file.duration)
                    var covered = 0.0
                    if let plan {
                        let at = CMTimeAdd(cursor, CMTime(seconds: plan.lead, preferredTimescale: 600))
                        let part = CMTimeRange(start: CMTime(seconds: plan.sourceStart, preferredTimescale: 600),
                                               duration: CMTime(seconds: plan.duration, preferredTimescale: 600))
                        try file.track.insertTimeRange(part, of: file.source, at: at)
                        covered = plan.lead + plan.duration
                    }
                    if file.holds {
                        try holdLastPicture(of: file.source, duration: file.duration, in: file.track,
                                            at: CMTimeAdd(cursor, CMTime(seconds: covered, preferredTimescale: 600)),
                                            until: CMTimeAdd(cursor, range.duration))
                    }
                }
            }
            if let compAudio {
                if separate && piece.segmentIndex == 0 {
                    compAudio.insertEmptyTimeRange(CMTimeRange(start: cursor, duration: range.duration))
                } else if let audio = source.audio {
                    try compAudio.insertTimeRange(range, of: audio, at: cursor)
                } else {
                    compAudio.insertEmptyTimeRange(CMTimeRange(start: cursor, duration: range.duration))
                }
            }
            editedStarts.append(editedCursor)
            editedLengths.append(range.duration.seconds)
            editedCursor += range.duration.seconds
            cursor = CMTimeAdd(cursor, range.duration)
        }
        guard !editedStarts.isEmpty else { throw BuildError.nothingToExport }
        // Each file's own orientation, for a player that uses no composition.
        compVideo.preferredTransform = try await load(0).info.transform

        // Speed: latest range first so earlier ones stay valid while scaling.
        for range in speed.sorted(by: { $0.start > $1.start }) where abs(range.factor - 1) > 0.01 {
            let length = range.end - range.start
            guard length > 0.1 else { continue }
            composition.scaleTimeRange(
                CMTimeRange(start: CMTime(seconds: range.start, preferredTimescale: 600),
                            duration: CMTime(seconds: length, preferredTimescale: 600)),
                toDuration: CMTime(seconds: length / range.factor, preferredTimescale: 600))
        }

        var placements: [Placement] = []
        for (position, piece) in pieces.enumerated() where position < editedStarts.count {
            let start = EditTimeline.finalTime(fromEdited: editedStarts[position], ranges: speed)
            let end = EditTimeline.finalTime(fromEdited: editedStarts[position] + editedLengths[position],
                                             ranges: speed)
            placements.append(Placement(start: start, end: end, segmentIndex: piece.segmentIndex))
        }
        // Segments with nothing kept were never opened; they just need a slot.
        let canvas = try await load(0).info.size
        let infos = urls.indices.map { index in
            loaded[index]?.info ?? SegmentInfo(url: urls[index], size: canvas, transform: .identity)
        }
        var built = Built(composition: composition, infos: infos, placements: placements,
                          voiceTracks: voiceTracks.map(\.track))
        if !separate { built.recordingAudio = compAudio }
        if let program {
            built.programTracks = TakeTrackIDs(ids: programIDs, source: program)
            built.layerMap = LayerTimeMap(pieces: layerPieces, speed: speed, videoStart: videoStart)
        }
        return built
    }

    /// R148.3: a picture that did not change was written only once a second, so a file can end before the piece does. Its
    /// last moment is stretched over what is left.
    private static func holdLastPicture(of source: AVAssetTrack, duration: Double, in track: AVMutableCompositionTrack,
                                        at: CMTime, until: CMTime) throws {
        let gap = CMTimeSubtract(until, at)
        let sliver = min(1.0 / 30, duration)
        guard gap.seconds > 0.01, sliver > 0 else { return }
        let part = CMTimeRange(start: CMTime(seconds: duration - sliver, preferredTimescale: 6000),
                               duration: CMTime(seconds: sliver, preferredTimescale: 6000))
        try track.insertTimeRange(part, of: source, at: at)
        track.scaleTimeRange(CMTimeRange(start: at, duration: part.duration), toDuration: gap)
    }

    /// Where the first picture appears on the asset's timeline. A leading empty
    /// edit (an MP4 whose video starts late) shows up as an empty first segment,
    /// while the track's own `timeRange.start` stays 0, so the segments are what
    /// tell. 0 for an ordinary file. Spec: editor-voice-tracks R4.1.
    static func firstVideoTime(of track: AVAssetTrack) async -> Double {
        guard let segments = try? await track.load(.segments),
              let first = segments.first(where: { !$0.isEmpty }) else { return 0 }
        let start = first.timeMapping.target.start.seconds
        return start.isFinite ? max(0, start) : 0
    }

    /// One volume per voice track, as audio-mix parameters. The preview and the
    /// export both take their voices' balance from here (Spec: editor-voice-tracks
    /// R3.3). `volumes` is in the order of the files given to `build`.
    static func voiceMixParameters(for built: Built, volumes: [Float]) -> [AVMutableAudioMixInputParameters] {
        zip(built.voiceTracks, volumes).map { track, volume in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(volume, at: .zero)
            return parameters
        }
    }

    /// The whole audio mix: the voices' balance plus any extra parameters (the
    /// background music's). Nil when there is nothing to set.
    static func audioMix(for built: Built, volumes: [Float], recordingVolume: Float = 1,
                         extra: [AVAudioMixInputParameters] = []) -> AVAudioMix? {
        var parameters: [AVAudioMixInputParameters] = voiceMixParameters(for: built, volumes: volumes)
        if recordingVolume != 1, let track = built.recordingAudio {
            let own = AVMutableAudioMixInputParameters(track: track)
            own.setVolume(recordingVolume, at: .zero)
            parameters.append(own)
        }
        parameters += extra
        guard !parameters.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        return mix
    }

    /// Where a segment's picture goes on the render: its own orientation, then
    /// scale-to-fit on the canvas, then the crop's shift. Top-left pixel space.
    static func layerTransform(info: SegmentInfo, geometry: Geometry) -> CGAffineTransform {
        let f = EditSequence.fit(source: info.size, canvas: geometry.canvas)
        return info.transform
            .concatenating(CGAffineTransform(scaleX: f.scale, y: f.scale))
            .concatenating(CGAffineTransform(translationX: f.tx - geometry.cropOrigin.x,
                                             y: f.ty - geometry.cropOrigin.y))
    }

    /// The layer-instruction composition: one transform per stretch, switching
    /// at the pieces' boundaries. Nil when the crop leaves nothing to render.
    static func videoComposition(for built: Built, crop: CGRect?) -> AVMutableVideoComposition? {
        guard let first = built.infos.first else { return nil }
        let geometry = geometry(canvas: first.size, crop: crop)
        guard geometry.isValid,
              let track = built.composition.tracks(withMediaType: .video).first else { return nil }

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        var lastTransform: CGAffineTransform?
        for placement in built.placements {
            let transform = layerTransform(info: built.infos[placement.segmentIndex], geometry: geometry)
            if lastTransform == nil || transform != lastTransform! {
                layer.setTransform(transform, at: CMTime(seconds: placement.start, preferredTimescale: 6000))
                lastTransform = transform
            }
        }
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: built.composition.duration)
        instruction.layerInstructions = [layer]

        let composition = AVMutableVideoComposition()
        composition.renderSize = geometry.renderSize
        composition.frameDuration = CMTime(value: 1, timescale: 60)
        composition.instructions = [instruction]
        return composition
    }

    // MARK: Program drawing (R64.3)

    /// The ONE video composition for a take composed with the program's own drawing: the preview item and the export both call
    /// it. A stretch of the take is drawn from its layers by a `TakeComposer` (the arrangement laid over the take's layout
    /// timeline); a stretch of a joined clip is its picture, fitted. `crop` is the editor's one crop. `post` draws the editor's effects over the result; it gets the
    /// composition time, so the preview can map it onto the effects' own timeline.
    static func programVideoComposition(for built: Built, composer: TakeFrameDrawing, crop: CGRect?,
                                        post: (@Sendable (CIImage, Double) -> CIImage)? = nil,
                                        overlays: FinishedVideo.EditOverlays? = nil) -> AVMutableVideoComposition? {
        guard let ids = built.programTracks, let map = built.layerMap, let first = built.infos.first,
              !built.placements.isEmpty,
              let pictureTrack = built.composition.tracks(withMediaType: .video).first else { return nil }
        let geometry = geometry(canvas: first.size, crop: crop)
        guard geometry.isValid else { return nil }
        let recipe = LayerRecipe(map: map, geometry: geometry, infos: built.infos, post: post, overlays: overlays)

        var instructions: [LayerInstruction] = []
        var cursor = CMTime.zero
        for (position, placement) in built.placements.enumerated() {
            let isLast = position == built.placements.count - 1
            let end = isLast ? built.composition.duration : CMTime(seconds: placement.end, preferredTimescale: 6000)
            guard end > cursor else { continue }
            if placement.segmentIndex == 0 {
                for part in programParts(from: cursor, to: end, ids: ids, composer: composer, map: map) {
                    instructions.append(LayerInstruction(timeRange: part.range, kind: .program(ids: ids, composer: composer),
                                                         recipe: recipe, tracks: part.tracks))
                }
            } else {
                instructions.append(LayerInstruction(timeRange: CMTimeRange(start: cursor, end: end),
                                                     kind: .clip(track: pictureTrack.trackID, segment: placement.segmentIndex),
                                                     recipe: recipe))
            }
            cursor = end
        }
        guard !instructions.isEmpty else { return nil }
        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = LayerVideoCompositor.self
        composition.renderSize = geometry.renderSize
        composition.frameDuration = CMTime(value: 1, timescale: 60)
        composition.instructions = instructions
        return composition
    }

    /// R148: a stretch of the take cut where the pictures to decode change, so a meeting with ten files decodes the two on
    /// screen. A take whose composer names no changes is one part, as before. Neighbours that read the same are joined.
    private static func programParts(from start: CMTime, to end: CMTime, ids: TakeTrackIDs, composer: TakeFrameDrawing,
                                     map: LayerTimeMap) -> [(range: CMTimeRange, tracks: [CMPersistentTrackID]?)] {
        let changes = composer.trackChanges
        guard !changes.isEmpty else { return [(CMTimeRange(start: start, end: end), nil)] }
        var cuts = [start]
        for t in changes.flatMap(map.finalTimes(atRecording:)).sorted() {
            // Rounded up: a frame at the cut must already see the change.
            let at = CMTime(value: CMTimeValue((t * 6000 - 0.000001).rounded(.up)), timescale: 6000)
            if CMTimeSubtract(at, cuts[cuts.count - 1]).seconds > 0.002, CMTimeSubtract(end, at).seconds > 0.002 { cuts.append(at) }
        }
        cuts.append(end)
        var parts: [(range: CMTimeRange, tracks: [CMPersistentTrackID]?)] = []
        for (a, b) in zip(cuts, cuts.dropFirst()) {
            let from = map.recordingTime(atFinal: a.seconds) ?? 0
            let to = map.recordingTime(atFinal: max(a.seconds, b.seconds - 0.001)) ?? from
            let tracks = composer.requiredTracks(ids, from: from, to: to).sorted()
            if let last = parts.last, last.tracks == tracks {
                parts[parts.count - 1].range = CMTimeRange(start: last.range.start, end: b)
            } else {
                parts.append((CMTimeRange(start: a, end: b), tracks))
            }
        }
        return parts
    }
}
