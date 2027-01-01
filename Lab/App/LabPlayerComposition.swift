//
//  LabPlayerComposition.swift
//
//  The player's one composition: a tester's screen and camera layers and the take's voices, all from time zero, with the
//  layers the watcher turned off left out (nothing on disk changes). A layer file whose first picture is later than the
//  take's start holds that picture from time zero, so a take never opens on black. Tested in LabStartRulesTests.
//
import AVFoundation
import CoreMedia
import Foundation

enum LabPlayerComposition {
    struct Built {
        var composition: AVMutableComposition
        var video: AVVideoComposition?
        var screenSize: CGSize?
        /// Seconds until the screen file's first picture.
        var screenStart: Double
        var duration: Double
        var micID: CMPersistentTrackID?
        var controlID: CMPersistentTrackID?
        var soundID: CMPersistentTrackID?
    }

    /// `asset`: how a file is opened (a streamed one needs its loader). `offsets`: when a sound starts, in seconds after
    /// the take's zero. `fromZero`: every picture starts at zero, as the copies made for the web do.
    static func build(device: LabTakeContents.DeviceTracks, control: URL?, showScreen: Bool = true, showCamera: Bool = true,
                      asset open: (URL) -> AVURLAsset = { AVURLAsset(url: $0) }, offsets: [URL: Double] = [:], fromZero: Bool = false) async -> Built? {
        let comp = AVMutableComposition()
        var duration = 0.0
        var screenSize: CGSize?
        var screenStart = 0.0
        var screenTrack: AVMutableCompositionTrack?
        var cameraTrack: AVMutableCompositionTrack?
        var cameraSize: CGSize?

        /// A hidden layer still counts for the take's length and shape.
        func addVideo(_ url: URL, shown: Bool) async -> (AVMutableCompositionTrack?, CGSize, Double)? {
            let asset = open(url)
            guard let source = try? await asset.loadTracks(withMediaType: .video).first,
                  let range = try? await source.load(.timeRange), let size = try? await source.load(.naturalSize) else { return nil }
            duration = max(duration, range.end.seconds)
            guard shown else { return (nil, size, fromZero ? 0 : await LabVideoStart.firstPicture(of: source, in: asset).seconds) }
            guard let track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            if fromZero {
                guard (try? track.insertTimeRange(range, of: source, at: .zero)) != nil else { return nil }
                return (track, size, 0)
            }
            let first = await LabVideoStart.insert(source, of: asset, range: range, into: track)
            return (track, size, first.seconds)
        }
        func addAudio(_ url: URL?) async -> CMPersistentTrackID? {
            guard let url else { return nil }
            let asset = open(url)
            guard let source = try? await asset.loadTracks(withMediaType: .audio).first,
                  var range = try? await source.load(.timeRange),
                  let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            var at = CMTime.zero
            let offset = offsets[url] ?? 0
            // Started before the take: its first part is left out. Started after: it comes in then.
            if offset < 0 { range = CMTimeRange(start: range.start + CMTime(seconds: -offset, preferredTimescale: 1000), end: range.end) }
            else if offset > 0 { at = CMTime(seconds: offset, preferredTimescale: 1000) }
            guard range.duration > .zero else { return track.trackID }
            try? track.insertTimeRange(range, of: source, at: at)
            duration = max(duration, (at + range.duration).seconds)
            return track.trackID
        }
        if let url = device.screenFile, let (track, size, first) = await addVideo(url, shown: showScreen) {
            screenTrack = track; screenSize = size; screenStart = first
        }
        if let url = device.cameraFile, let (track, size, _) = await addVideo(url, shown: showCamera) { cameraTrack = track; cameraSize = size }
        let micID = await addAudio(device.micFile)
        let controlID = await addAudio(control)
        let soundID = await addAudio(device.soundFile)
        guard screenSize != nil || cameraSize != nil || micID != nil || soundID != nil else { return nil }

        var video: AVVideoComposition?
        if let render = screenSize, comp.duration > .zero, screenTrack != nil || cameraTrack != nil {
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: comp.duration)
            var layers: [AVMutableVideoCompositionLayerInstruction] = []
            if let cameraTrack, let cameraSize {
                let full = CGRect(origin: .zero, size: render)
                let aspect = cameraSize.width / max(1, cameraSize.height)
                // In the corner over the screen; with the screen hidden it has the whole frame.
                let rect = screenTrack != nil ? LabGeometryRules.cameraRect(in: full, cameraAspect: aspect)
                    : AVMakeRect(aspectRatio: cameraSize, insideRect: full)
                let li = AVMutableVideoCompositionLayerInstruction(assetTrack: cameraTrack)
                let scale = rect.width / max(1, cameraSize.width)
                li.setTransform(CGAffineTransform(scaleX: scale, y: scale).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)), at: .zero)
                layers.append(li)
            }
            if let screenTrack { layers.append(AVMutableVideoCompositionLayerInstruction(assetTrack: screenTrack)) }
            instruction.layerInstructions = layers
            let vc = AVMutableVideoComposition()
            vc.renderSize = render
            vc.frameDuration = CMTime(value: 1, timescale: 30)
            vc.instructions = [instruction]
            video = vc
        }
        return Built(composition: comp, video: video, screenSize: screenSize, screenStart: screenStart, duration: duration,
                     micID: micID, controlID: controlID, soundID: soundID)
    }
}

/// Part of the player's composition as a file: an .mp4, or an .m4a when there is only sound.
enum LabClipExport {
    /// A camera on its own has a picture and no video composition.
    static func hasPicture(_ asset: AVAsset) -> Bool {
        (asset as? AVComposition)?.tracks.contains { $0.mediaType == .video } ?? false
    }

    static func export(asset: AVAsset, video: AVVideoComposition?, audio: AVAudioMix?, rangeMs: ClosedRange<Int>, to url: URL) async -> Bool {
        let picture = video != nil || hasPicture(asset)
        let preset = picture ? AVAssetExportPresetHighestQuality : AVAssetExportPresetAppleM4A
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { return false }
        session.videoComposition = video
        session.audioMix = audio
        session.timeRange = CMTimeRange(start: CMTime(value: Int64(rangeMs.lowerBound), timescale: 1000),
                                        end: CMTime(value: Int64(rangeMs.upperBound), timescale: 1000))
        // The person already agreed to replace a file of this name.
        try? FileManager.default.removeItem(at: url)
        session.outputURL = url
        session.outputFileType = picture ? .mp4 : .m4a
        await session.export()
        return session.status == .completed
    }
}

/// A layer file's first picture can be seconds after the take began, and a player would show black until then. The
/// composition holds that first picture from time zero instead.
enum LabVideoStart {
    /// The track time of the first picture (zero when the file starts with one, or cannot be read).
    static func firstPicture(of source: AVAssetTrack, in asset: AVAsset) async -> CMTime {
        var start = CMTime.zero
        if let segments = try? await source.load(.segments), let first = segments.first(where: { !$0.isEmpty }) {
            start = first.timeMapping.target.start
        }
        guard let reader = try? AVAssetReader(asset: asset) else { return start }
        let output = AVAssetReaderTrackOutput(track: source, outputSettings: nil)
        guard reader.canAdd(output) else { return start }
        reader.add(output)
        guard reader.startReading() else { return start }
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            let time = CMSampleBufferGetOutputPresentationTimeStamp(sample)
            return time.isNumeric ? CMTimeMaximum(start, time) : start
        }
        return start
    }

    /// Puts `source` into `track` at time zero, its first picture held still until its own time. Returns that time.
    static func insert(_ source: AVAssetTrack, of asset: AVAsset, range: CMTimeRange, into track: AVMutableCompositionTrack) async -> CMTime {
        let first = await firstPicture(of: source, in: asset)
        let frame = CMTime(value: 1, timescale: 30)
        guard first > .zero, first + frame < range.end else {
            try? track.insertTimeRange(range, of: source, at: .zero)
            return .zero
        }
        do {
            try track.insertTimeRange(CMTimeRange(start: first, duration: frame), of: source, at: .zero)
            track.scaleTimeRange(CMTimeRange(start: .zero, duration: frame), toDuration: first)
            try track.insertTimeRange(CMTimeRange(start: first, end: range.end), of: source, at: first)
        } catch {
            track.removeTimeRange(track.timeRange)
            try? track.insertTimeRange(range, of: source, at: .zero)
        }
        return first
    }
}
