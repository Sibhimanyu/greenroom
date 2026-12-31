//
//  FinishedVideo.swift
//  Greenroom
//
//  The ONE way any output gets its picture (docs/specs/studio-recording.md R63.6, R62.1). A take's MP4 has no chat and no
//  reactions in it; they are kept in the take's layout timeline (`OverlayBurnIn`, drawn by the program's own `OverlayDrawing`,
//  minus what was removed in the Timeline). Every output asks here for its picture:
//
//    - a file for an upload or Screenroom (`finishedFile`): the take itself when nothing needs drawing, else a drawn copy;
//    - a cut for a clip (`cut`): a lossless copy of the stretch when nothing shows in it, else a drawn re-encode;
//    - the clip buffer's replay file (`replay`): a tail of a take that is still rolling, found by `noteReplay`;
//    - Edit mode's picture (`overlays(forEditOf:...)` and `editComposition`): the SAME function for the preview and the save,
//      so what is seen is what is saved, with crops, cuts, speed changes and joined takes (each take draws its own chat).
//
//  A take from before R63.6 has them burned in: it passes through unchanged. The decisions are `FinishedVideoRules`.
//  Edit mode's composed path (a take drawn from its layers) draws them in `TakeComposer` through the same `OverlayBurnIn`
//  (its joined clips through `EditOverlays`, as in the flat path);
//  `composedEdit` is its door, so compose plugs into this module and is not a second way out.
//
//  Spec: studio-recording R63.6
//

import AVFoundation
import CoreImage
import Foundation

struct FinishedVideo {
    /// Where a file's first frame sits in the take.
    enum Start: Equatable {
        case at(Double)
        /// The file is the TAIL of a take that was still rolling when it was saved (a clip-buffer replay): this is the take's
        /// time at the file's end.
        case endsAt(Double)
    }

    enum Failure: LocalizedError {
        case noVideoTrack
        case nothingToExport
        case noExportSession
        case exportFailed(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "The recording has no picture."
            case .nothingToExport: return "That stretch of the recording is empty."
            case .noExportSession: return "This Mac couldn't open an export session for that recording."
            case .exportFailed(let reason): return reason
            }
        }
    }

    /// The picture file, as recorded.
    let file: URL
    /// What to draw over it; nil when the picture already has it (an older take) or nothing was ever on.
    let overlays: OverlayBurnIn?
    let start: Start

    init(file: URL, overlays: OverlayBurnIn?, start: Start = .at(0)) {
        self.file = file
        self.overlays = overlays
        self.start = start
    }

    /// A take's own MP4.
    static func of(_ take: URL) -> FinishedVideo { FinishedVideo(file: take, overlays: OverlayBurnIn.forTake(take)) }

    func fileStart(duration: Double) -> Double {
        switch start {
        case .at(let seconds): return seconds
        case .endsAt(let seconds): return FinishedVideoRules.fileStart(endsAt: seconds, fileDuration: duration)
        }
    }

    /// `range` is in the FILE's seconds (nil: all of it).
    func plan(range: ClosedRange<Double>? = nil, fileDuration: Double) -> FinishedVideoRules.Plan {
        guard let overlays else { return .asRecorded }
        let origin = fileStart(duration: fileDuration)
        let takeRange = range.map { ($0.lowerBound + origin)...($0.upperBound + origin) }
            ?? origin...(origin + fileDuration)
        return FinishedVideoRules.plan(timeline: overlays.timeline, edits: overlays.edits, range: takeRange, floats: overlays.floats)
    }

    // MARK: A file (upload, Screenroom)

    /// A file holding the finished picture.
    struct Finished {
        let url: URL
        /// True when `url` is a copy made for this output: the caller removes it with `discard()` once it is done.
        let isCopy: Bool
        func discard() { if isCopy { try? FileManager.default.removeItem(at: url) } }
    }

    /// The take's picture with chat and reactions drawn in: the file itself when nothing needs drawing (no copy, no wait), else a
    /// drawn copy in the temporary folder.
    func finishedFile(onProgress: @escaping (Double) -> Void = { _ in }) async throws -> Finished {
        let total = (try? await AVURLAsset(url: file).load(.duration).seconds) ?? 0
        guard total > 0, plan(fileDuration: total) == .drawOverlays else { return Finished(url: file, isCopy: false) }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("greenroom-finished-\(UUID().uuidString)").appendingPathExtension("mp4")
        try await render(range: nil, to: output, onProgress: onProgress)
        return Finished(url: output, isCopy: true)
    }

    // MARK: A cut (clip)

    /// Writes `range` (the file's seconds) to `output` and returns its length. Nothing showing in the stretch: the bytes are
    /// copied across (a cut on a keyframe, nothing lost). Otherwise the chat and reactions are drawn in, which re-encodes.
    @discardableResult
    func cut(range: ClosedRange<Double>, to output: URL, onProgress: @escaping (Double) -> Void = { _ in }) async throws -> Double {
        let asset = AVURLAsset(url: file)
        let total = (try? await asset.load(.duration).seconds) ?? 0
        try? FileManager.default.removeItem(at: output)
        if plan(range: range, fileDuration: total) == .drawOverlays {
            try await render(range: range, to: output, onProgress: onProgress)
        } else {
            try await copyCut(asset: asset, range: range, to: output)
        }
        return (try? await AVURLAsset(url: output).load(.duration).seconds) ?? (range.upperBound - range.lowerBound)
    }

    private func copyCut(asset: AVAsset, range: ClosedRange<Double>, to output: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw Failure.noExportSession
        }
        session.outputURL = output
        session.outputFileType = session.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
        session.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                                        duration: CMTime(seconds: range.upperBound - range.lowerBound, preferredTimescale: 600))
        session.shouldOptimizeForNetworkUse = false
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            // The completion-handler form: the async one is macOS 15 and this app targets 14.
            session.exportAsynchronously { continuation.resume() }
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw Failure.exportFailed(session.error?.localizedDescription ?? "The export stopped before it finished.")
        }
    }

    // MARK: Drawing a stretch of one file

    /// `range` in the file's seconds (nil: all of it), drawn and written through the same engine as Edit mode's Save.
    private func render(range: ClosedRange<Double>?, to output: URL, onProgress: @escaping (Double) -> Void) async throws {
        let asset = AVURLAsset(url: file)
        let total = try await asset.load(.duration).seconds
        guard let source = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideoTrack }
        let low = max(0, range?.lowerBound ?? 0)
        let high = min(total, range?.upperBound ?? total)
        guard high - low > 0.05 else { throw Failure.nothingToExport }
        let stretch = CMTimeRange(start: CMTime(seconds: low, preferredTimescale: 600),
                                  duration: CMTime(seconds: high - low, preferredTimescale: 600))

        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw Failure.noVideoTrack
        }
        try video.insertTimeRange(stretch, of: source, at: .zero)
        video.preferredTransform = try await source.load(.preferredTransform)
        for sound in try await asset.loadTracks(withMediaType: .audio) {
            if let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try? track.insertTimeRange(stretch, of: sound, at: .zero)
            }
        }

        let painter = overlays?.painter()
        let origin = fileStart(duration: total)
        let drawn = AVMutableVideoComposition(asset: composition) { request in
            let image = request.sourceImage
            request.finish(with: painter?.draw(over: image, at: FinishedVideoRules.takeTime(
                compositionTime: request.compositionTime.seconds, rangeStart: low, fileStart: origin)) ?? image, context: nil)
        }
        try await FastExportEngine.render(asset: composition, videoComposition: drawn, audioMix: nil, to: output,
                                          fileType: .mp4, hevc: false, maxHeight: nil, onProgress: onProgress)
    }

    // MARK: Edit mode (preview and save)

    /// What draws each segment's own chat and reactions over an edit: the kept pieces and speed ranges map a frame's time in the
    /// edit back to the time in the take it came from. Built once for the preview and once for a save, by the same function.
    struct EditOverlays: @unchecked Sendable {
        fileprivate let painters: [Int: OverlayBurnIn.Painter]
        fileprivate let maps: [Int: LayerTimeMap]

        /// `image` is the segment's own frame (before a fit or a crop); `time` is the composition's time. Left as it is when the
        /// segment has nothing to draw or the time falls in no kept piece of it.
        func draw(over image: CIImage, segment: Int, at time: Double) -> CIImage {
            guard let painter = painters[segment], let take = maps[segment]?.recordingTime(atFinal: time) else { return image }
            return painter.draw(over: image, at: take)
        }
    }

    /// Nil when no segment has anything to draw (every older take, or no chat): Edit mode then keeps its plain paths.
    /// `removals` is what a saved version took out of the first take (EX7); nil, and for every joined take, what the take's
    /// own draft says now.
    static func overlays(forEditOf segmentURLs: [URL], pieces: [EditSequence.Piece], speed: [EditSpeedRange],
                         removals: TimelineEdits? = nil, joined: [URL: TimelineEdits] = [:]) -> EditOverlays? {
        var painters: [Int: OverlayBurnIn.Painter] = [:]
        for (index, url) in segmentURLs.enumerated() {
            let burnIn: OverlayBurnIn?
            if let removed = url == segmentURLs.first ? removals : joined[url] {
                burnIn = OverlayBurnIn.make(timeline: TakeFolder.layout(of: url), edits: removed,
                                            reactions: ReactionLogStore.load(for: url), take: url)
            } else {
                burnIn = of(url).overlays
            }
            if let painter = burnIn?.painter() { painters[index] = painter }
        }
        guard !painters.isEmpty else { return nil }
        return EditOverlays(painters: painters, maps: FinishedVideoRules.segmentTimeMaps(pieces: pieces, speed: speed))
    }

    /// The edit's picture with the overlays on it: each clip is scaled to fit the first clip's canvas and centred, the crop is cut
    /// out, then `post` (the editor's effects, given the composition's time) is laid on. The overlays are drawn first, on each
    /// clip's own frame, so a crop shows the part of them inside it. The preview and the save both call this.
    static func editComposition(for asset: AVAsset, geometry: EditComposition.Geometry,
                                infos: [EditComposition.SegmentInfo], placements: [EditComposition.Placement],
                                overlays: EditOverlays, post: (@Sendable (CIImage, Double) -> CIImage)?) -> AVMutableVideoComposition {
        let rect = CGRect(origin: .zero, size: geometry.renderSize)
        let black = CIImage(color: .black).cropped(to: rect)
        let composition = AVMutableVideoComposition(asset: asset) { request in
            let t = request.compositionTime.seconds
            let index = EditComposition.Built.segmentIndex(at: t, in: placements)
            let source = infos.indices.contains(index) ? infos[index].size : geometry.canvas
            let f = EditSequence.fit(source: source, canvas: geometry.canvas)
            // CoreImage is bottom-left origin; the canvas maths is top-left.
            let bottom = geometry.canvas.height - f.ty - source.height * f.scale
            let cropBottom = geometry.canvas.height - geometry.cropOrigin.y - geometry.renderSize.height
            var image = overlays.draw(over: request.sourceImage, segment: index, at: t)
                .transformed(by: CGAffineTransform(scaleX: f.scale, y: f.scale))
                .transformed(by: CGAffineTransform(translationX: f.tx - geometry.cropOrigin.x, y: bottom - cropBottom))
                .composited(over: black)
                .cropped(to: rect)
            if let post { image = post(image, t) }
            request.finish(with: image, context: nil)
        }
        composition.renderSize = geometry.renderSize
        return composition
    }

    /// The edit's picture for a take composed from its layers ("Edit from layers", `TakeComposer`: the arrangement and the timed
    /// edits over the take's layout, the chat and reactions drawn in): the one composition the preview, the save and the Watch
    /// page call, so what is seen is what is saved. The flat path above is `editComposition`; there is no third way to a picture.
    static func composedEdit(for built: EditComposition.Built, composer: TakeFrameDrawing, crop: CGRect?,
                             post: (@Sendable (CIImage, Double) -> CIImage)?,
                             overlays: EditOverlays? = nil) -> AVMutableVideoComposition? {
        EditComposition.programVideoComposition(for: built, composer: composer, crop: crop, post: post, overlays: overlays)
    }

    // MARK: Clip buffer

    /// A replay file is the tail of a take that was still rolling: which take, and its time at the file's end.
    private final class ReplayOrigins: @unchecked Sendable {
        private let lock = NSLock()
        private var origins: [URL: (take: URL, endsAt: Double)] = [:]
        func note(_ file: URL, take: URL, endsAt: Double) { lock.lock(); origins[file.standardizedFileURL] = (take, endsAt); lock.unlock() }
        func origin(_ file: URL) -> (take: URL, endsAt: Double)? { lock.lock(); defer { lock.unlock() }; return origins[file.standardizedFileURL] }
        func forget(_ file: URL) { lock.lock(); origins[file.standardizedFileURL] = nil; lock.unlock() }
    }
    private static let replays = ReplayOrigins()

    /// The recorder saved a clip-buffer replay while `take` was rolling, `endsAt` seconds in. A buffer kept with no recording has
    /// no timeline, so nothing is noted and its clips come out as the buffer saw them.
    static func noteReplay(_ file: URL, of take: URL, endsAt: Double) { replays.note(file, take: take, endsAt: endsAt) }
    static func forgetReplay(_ file: URL) { replays.forget(file) }

    /// A clip-buffer replay file.
    static func replay(_ file: URL) -> FinishedVideo {
        guard let origin = replays.origin(file) else { return FinishedVideo(file: file, overlays: nil) }
        return FinishedVideo(file: file, overlays: OverlayBurnIn.forTake(origin.take), start: .endsAt(origin.endsAt))
    }
}
