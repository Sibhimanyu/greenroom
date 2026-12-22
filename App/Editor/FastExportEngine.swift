//
//  FastExportEngine.swift
//  Greenroom
//
//  The one writer every export goes through (Edit mode's Save, and `FinishedVideo` for clips, uploads and Screenroom): a hardware
//  reader to writer pass at the recorder's own encoder settings. Moved out of `VideoExporter.swift` unchanged so the finished-video
//  tests can compile it without the Edit mode effects.
//
import AVFoundation
import CoreImage
import Foundation

// MARK: - Fast export engine

/// Reader→writer export with the recorder's own encoder settings: hardware
/// HEVC/H.264 at EditorConfig.bitsPerPixel with a long GOP. AVAssetExportSession
/// with any videoComposition software-re-encodes at ~1× realtime and ~22Mbps;
/// this engine measured several times faster at a fraction of the size.
enum FastExportEngine {
    enum ExportError: LocalizedError {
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

    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    static func render(asset: AVAsset,
                       videoComposition: AVVideoComposition?,
                       audioMix: AVAudioMix?,
                       audioPitch: AVAudioTimePitchAlgorithm = .timeDomain,
                       to outputURL: URL,
                       fileType: AVFileType,
                       hevc: Bool,
                       maxHeight: Int? = nil,
                       onProgress: @escaping (Double) -> Void) async throws {
        let duration = try await asset.load(.duration).seconds
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw ExportError.nothingToExport
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        var size = videoComposition?.renderSize ?? naturalSize
        size.width -= size.width.truncatingRemainder(dividingBy: 2)
        size.height -= size.height.truncatingRemainder(dividingBy: 2)
        // The size to write: the "For" choice's limit on the shorter side (R53). Frames are scaled on the way in.
        let target = SaveSizing.outputSize(width: size.width, height: size.height, maxHeight: maxHeight)
        let scaler: FrameScaler? = Int(size.width) == target.width && Int(size.height) == target.height
            ? nil : FrameScaler(width: target.width, height: target.height)
        let writtenSize = scaler == nil ? size : CGSize(width: target.width, height: target.height)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)

        let reader = try AVAssetReader(asset: asset)
        let videoOutput: AVAssetReaderOutput
        if let videoComposition {
            // BGRA here: Core Image handler compositions render in RGB.
            let compositionOutput = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks,
                                                                        videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
            compositionOutput.videoComposition = videoComposition
            videoOutput = compositionOutput
        } else {
            // No composition: stay in the decoder's native 4:2:0 so neither
            // the decoder nor the encoder pays for an RGB round-trip.
            videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ])
        }
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderAudioMixOutput?
        if !audioTracks.isEmpty {
            let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
            ])
            output.audioMix = audioMix
            output.audioTimePitchAlgorithm = audioPitch   // spectral only for speed edits
            output.alwaysCopiesSampleData = false
            reader.add(output)
            audioOutput = output
        }

        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        let bitrate = SaveSizing.bitrate(width: Int(writtenSize.width), height: Int(writtenSize.height), hevc: hevc)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : .h264,
            AVVideoWidthKey: Int(writtenSize.width),
            AVVideoHeightKey: Int(writtenSize.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                // 2s GOP, matching the recorder: exported files scrub fast.
                AVVideoMaxKeyFrameIntervalKey: 120,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)
        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audioInput = input
        }

        try Task.checkCancellation()
        guard reader.startReading() else {
            throw reader.error ?? ExportError.sessionFailed
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw writer.error ?? ExportError.sessionFailed
        }
        writer.startSession(atSourceTime: .zero)

        let readerBox = Box(reader)
        let writerBox = Box(writer)
        let stop = ExportStop()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let group = DispatchGroup()

                let videoQueue = DispatchQueue(label: "export.video")
                let videoPair = Box((videoOutput, videoInput))
                let scalerBox = Box(scaler)
                let video = ExportPump<CMSampleBuffer>(
                    group: group, stop: stop,
                    ready: { videoPair.value.1.isReadyForMoreMediaData },
                    next: { videoPair.value.0.copyNextSampleBuffer() },
                    append: { sample in
                        guard videoPair.value.1.append(scalerBox.value?.scaled(sample) ?? sample) else { return false }
                        if duration > 0 {
                            onProgress(min(0.98, CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration))
                        }
                        return true
                    },
                    finish: { if writerBox.value.status == .writing { videoPair.value.1.markAsFinished() } })
                videoInput.requestMediaDataWhenReady(on: videoQueue) { video.drain() }
                video.arm(on: videoQueue)

                if let audioOutput, let audioInput {
                    let audioQueue = DispatchQueue(label: "export.audio")
                    let audioPair = Box((audioOutput, audioInput))
                    let audio = ExportPump<CMSampleBuffer>(
                        group: group, stop: stop,
                        ready: { audioPair.value.1.isReadyForMoreMediaData },
                        next: { audioPair.value.0.copyNextSampleBuffer() },
                        append: { audioPair.value.1.append($0) },
                        finish: { if writerBox.value.status == .writing { audioPair.value.1.markAsFinished() } })
                    audioInput.requestMediaDataWhenReady(on: audioQueue) { audio.drain() }
                    audio.arm(on: audioQueue)
                }

                // A writer that fails (a full disk) may never ask for data again: watch for it, so the export ends at once.
                let finishQueue = DispatchQueue(label: "export.finish")
                let watch = Box(DispatchSource.makeTimerSource(queue: finishQueue))
                watch.value.schedule(deadline: .now() + 0.2, repeating: 0.2)
                watch.value.setEventHandler { if writerBox.value.status == .failed { stop.stop() } }
                watch.value.resume()

                group.notify(queue: finishQueue) {
                    let reader = readerBox.value
                    let writer = writerBox.value
                    watch.value.cancel()
                    let stopped = stop.isStopped
                    stop.release()
                    // Cancel, or a failed read or write: nothing of the half-made file is kept.
                    if stop.isCancelled || stopped || reader.status == .failed || writer.status == .failed {
                        let error: Error = stop.isCancelled ? CancellationError()
                            : writer.error ?? reader.error ?? ExportError.sessionFailed
                        reader.cancelReading()
                        if writer.status == .writing { writer.cancelWriting() }
                        continuation.resume(throwing: error)
                        return
                    }
                    writer.finishWriting {
                        if stop.isCancelled {
                            continuation.resume(throwing: CancellationError())
                        } else if writerBox.value.status == .completed {
                            continuation.resume()
                        } else {
                            continuation.resume(throwing: writerBox.value.error ?? ExportError.sessionFailed)
                        }
                    }
                }
            }
        } onCancel: {
            stop.cancel()
        }
    }
}

// MARK: - Stopping

/// Why a running export stops early: a cancel, or a write that failed. Every pump ends on its own queue.
final class ExportStop: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var cancelled = false
    private var hooks: [() -> Void] = []

    var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        stop()
    }

    func stop() {
        lock.lock()
        stopped = true
        let now = hooks
        hooks = []
        lock.unlock()
        now.forEach { $0() }
    }

    /// Runs `hook` when the export stops; at once when it already has.
    func onStop(_ hook: @escaping () -> Void) {
        lock.lock()
        if stopped { lock.unlock(); hook(); return }
        hooks.append(hook)
        lock.unlock()
    }

    /// The export is over: the pumps are let go.
    func release() { lock.lock(); hooks = []; lock.unlock() }
}

/// One track's read and append loop, driven by `drain` on its own queue. It leaves `group` exactly once: at the end of the
/// track, when an append fails (which stops the whole export without reading further) or when the export is stopped.
final class ExportPump<Sample>: @unchecked Sendable {
    private let group: DispatchGroup
    private let stop: ExportStop
    private let ready: () -> Bool
    private let next: () -> Sample?
    private let append: (Sample) -> Bool
    private let finish: () -> Void
    /// Only touched on the pump's queue.
    private var done = false

    init(group: DispatchGroup, stop: ExportStop, ready: @escaping () -> Bool, next: @escaping () -> Sample?,
         append: @escaping (Sample) -> Bool, finish: @escaping () -> Void) {
        self.group = group
        self.stop = stop
        self.ready = ready
        self.next = next
        self.append = append
        self.finish = finish
        group.enter()
    }

    /// Ends the pump on `queue` when the export stops, even if it is never asked for data again.
    func arm(on queue: DispatchQueue) {
        stop.onStop { queue.async { self.end() } }
    }

    func drain() {
        while !done, ready() {
            if stop.isStopped { return end() }
            guard let sample = next() else { return end() }
            if !append(sample) {
                stop.stop()
                return end()
            }
        }
    }

    private func end() {
        guard !done else { return }
        done = true
        finish()
        group.leave()
    }
}
