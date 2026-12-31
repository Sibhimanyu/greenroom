//
//  StageEncoder.swift
//  Greenroom
//
//  One AVAssetWriter, fed BGRA stage frames and microphone buffers.
//
//  Two shapes, one set of encoder settings:
//   - `.file`: a fragmented MP4 on disk. `RecordingSafety.apply` (the fragment interval) makes the
//     writer lay down a header first and then a self-contained fragment every
//     couple of seconds, so a crash or a power cut loses only the last
//     fragment, not the file. The file plays everywhere a normal .mp4 does.
//   - `.segments`: no file at all. The writer hands out an initialisation
//     segment and then media segments as Data, which `ClipRing` keeps in
//     memory (the clip buffer).
//
//  Not thread safe: the recorder calls it from one serial queue.
//
//  Settings (numbers in `StageEncoderRules`): hardware H.264 averaging 3.5 Mbps
//  at 1080p, scaled with the pixel count, and capped at 6 Mbps over any one
//  second. High
//  profile, no B-frames (so every timestamp is a presentation timestamp and a
//  passthrough cut never needs a frame from after the cut), a keyframe every
//  two seconds, AAC at 128 kbps, 48 kHz stereo.
//

import AVFoundation
import CoreMedia
import CoreVideo
import VideoToolbox
import Foundation

final class StageEncoder {
    enum Output {
        case file(URL)
        /// The writer cuts a segment at the first keyframe after `interval`.
        /// (Cutting by hand with flushSegment is passthrough-only, so it would
        /// need an encoder of our own; not worth it for a one-second gap.)
        case segments(interval: TimeInterval, start: CMTime, delegate: AVAssetWriterDelegate)
    }

    let size: CGSize
    let frameRate: Int

    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audio: AVAssetWriterInput?
    private let isSegmented: Bool

    private(set) var startTime: CMTime?
    private(set) var lastVideoTime: CMTime?
    /// Where the last written audio buffer ended, and how many overlapping ones were dropped (R13).
    private(set) var lastAudioEnd: CMTime?
    private(set) var audioOverlapDropped = 0
    private(set) var framesWritten = 0
    private(set) var videoNotReady = 0
    private(set) var audioNotReady = 0
    private(set) var audioWritten = 0
    private var finished = false
    /// Where the file ends, when it is known: the last picture then lasts to here and not as long as the one before it
    /// (studio-recording R148.3, a picture written once a second). Set before `finish`.
    var endTime: CMTime?

    /// An exception the writer raised, or a close it never answered.
    private var raised: String?
    static let notClosed = "its file did not finish closing"

    /// Runs a call that may raise. False, with `failure` set, when it did.
    @discardableResult
    private func guarded(_ block: () -> Void) -> Bool {
        guard let why = GRCatch(block) else { return true }
        raised = "the video writer refused: \(why)"
        return false
    }

    var failure: String? {
        raised ?? (writer.status == .failed
            ? Self.describe(writer.error) + " (last video \(lastVideoTime.map { String(format: "%.3f", $0.seconds) } ?? "none"), audio to \(lastAudioEnd.map { String(format: "%.3f", $0.seconds) } ?? "none"), \(audioOverlapDropped) overlapping audio dropped)"
            : nil)
    }

    /// The writer's error with its domain, code and underlying errors, so a failure in the log says why
    /// ("The operation could not be completed" alone did not, 2026-11-30).
    static func describe(_ error: Error?) -> String {
        guard let error else { return "the writer failed" }
        var parts = [error.localizedDescription]
        var e: NSError? = error as NSError
        var depth = 0
        while let n = e, depth < 4 {
            parts.append("[\(n.domain) \(n.code)]")
            e = n.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return parts.joined(separator: " ")
    }

    static func videoBitrate(for size: CGSize) -> Int { StageEncoderRules.averageBitrate(for: size) }

    /// Creates the writer; for `.file` also opens the file for writing. The
    /// session itself starts at the first video frame.
    ///
    /// `layer` swaps the recording's H.264 settings for a layer file's (docs/specs/recording-layers.md):
    /// its codec, bitrates and container, never any audio. Everything else (the fragmented file, the crash
    /// safety rule that a keyframe starts every fragment, no B-frames) is shared.
    init(output: Output, size: CGSize, frameRate: Int, withAudio: Bool, layer: LayerEncoderProfile? = nil) throws {
        self.size = size
        self.frameRate = frameRate
        switch output {
        case .file(let url):
            let fileType: AVFileType = url.pathExtension.lowercased() == "mov" ? .mov : .mp4
            writer = try AVAssetWriter(outputURL: url, fileType: fileType)
            RecordingSafety.apply(to: writer, fragmentSeconds: layer?.fragmentSeconds ?? StageEncoderRules.fragmentSeconds)
            isSegmented = false
        case .segments(let interval, let start, let delegate):
            writer = AVAssetWriter(contentType: .mpeg4Movie)
            writer.outputFileTypeProfile = .mpeg4AppleHLS
            writer.preferredOutputSegmentInterval = CMTime(seconds: interval, preferredTimescale: 600)
            writer.initialSegmentStartTime = start
            writer.delegate = delegate
            isSegmented = true
        }
        writer.shouldOptimizeForNetworkUse = false

        // Declared before `writer` is configured, but only read here: the
        // segment shape decides it (see `.segments`).
        let keyframeSeconds: Double = { if case .segments(let i, _, _) = output { return min(StageEncoderRules.keyframeSeconds, i) } else { return StageEncoderRules.keyframeSeconds } }()
        let limit = layer?.dataRateLimit ?? StageEncoderRules.dataRateLimit(for: size)
        let keyframes = max(Int(Double(frameRate) * keyframeSeconds), 1)
        let videoSettings: [String: Any] = layer.map { Self.layerSettings($0, size: size, frameRate: frameRate) } ?? [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Self.videoBitrate(for: size),
                // Peak cap: no more than this many bytes in any one second.
                kVTCompressionPropertyKey_DataRateLimits as String: [limit.bytes, limit.seconds],
                AVVideoMaxKeyFrameIntervalKey: keyframes,
                AVVideoMaxKeyFrameIntervalDurationKey: keyframeSeconds,
                AVVideoExpectedSourceFrameRateKey: frameRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        // The input raises an exception, which ends the app, on a property its encoder lacks (the alpha codec without
        // the hardware has no DataRateLimits). So the encoder is asked first.
        let settings = try Self.askingTheEncoder(videoSettings, codec: layer?.codec, size: size)
        // Every call that can raise, in one place: a writer the Mac cannot serve throws, and fails alone.
        var made: (AVAssetWriterInput, AVAssetWriterInputPixelBufferAdaptor, AVAssetWriterInput?)?
        var problem: Error?
        let writer = self.writer
        let why = GRCatch {
            do { made = try Self.inputs(for: writer, settings: settings, size: size, withSound: withAudio && layer == nil) }
            catch { problem = error }
        }
        if let why { throw RecorderError.writerRejected(why) }
        if let problem { throw problem }
        guard let made else { throw RecorderError.writerRejected("video input") }
        (video, adaptor, audio) = made
    }

    private static func inputs(for writer: AVAssetWriter, settings: [String: Any], size: CGSize, withSound: Bool) throws
        -> (AVAssetWriterInput, AVAssetWriterInputPixelBufferAdaptor, AVAssetWriterInput?) {
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw RecorderError.writerRejected("this Mac cannot encode this video now")
        }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: video,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
            ])
        guard writer.canAdd(video) else { throw RecorderError.writerRejected("video input") }
        writer.add(video)

        var audio: AVAssetWriterInput?
        if withSound {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: StageEncoderRules.audioBitrate,
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw RecorderError.writerRejected("audio input") }
            writer.add(input)
            audio = input
        }

        guard writer.startWriting() else {
            throw RecorderError.writerRejected(writer.error?.localizedDescription ?? "startWriting failed")
        }
        return (video, adaptor, audio)
    }

    /// Properties an encoder may lack. They are left out when it does; everything else is never touched.
    static let optionalProperties: [String] = [
        kVTCompressionPropertyKey_DataRateLimits as String,
        kVTCompressionPropertyKey_TargetQualityForAlpha as String,
        kVTCompressionPropertyKey_AlphaChannelMode as String,
    ]

    /// Test seam: what "the encoder" supports; an answer of nil is no encoder at all. The app never sets it.
    nonisolated(unsafe) static var testEncoderProperties: ((CMVideoCodecType) -> Set<String>?)?

    private static func encoderProperties(_ codec: CMVideoCodecType, size: CGSize, spec: CFDictionary?) -> Set<String>? {
        if let testEncoderProperties { return testEncoderProperties(codec) }
        var found: CFDictionary?
        guard VTCopySupportedPropertyDictionaryForEncoder(width: Int32(size.width), height: Int32(size.height),
                                                          codecType: codec, encoderSpecification: spec,
                                                          encoderIDOut: nil, supportedPropertiesOut: &found) == noErr,
              let dictionary = found as? [String: Any] else { return nil }
        return Set(dictionary.keys)
    }

    /// `settings` without what the encoder for it does not support. A layer with no encoder for its codec throws, and
    /// fails alone; the recording itself (`layer` nil) goes on with the plain settings.
    static func askingTheEncoder(_ settings: [String: Any], codec layer: LayerEncoderProfile.Codec?, size: CGSize) throws -> [String: Any] {
        let codec: CMVideoCodecType
        switch layer {
        case .hevc: codec = kCMVideoCodecType_HEVC
        case .hevcWithAlpha: codec = kCMVideoCodecType_HEVCWithAlpha
        case .h264, nil: codec = kCMVideoCodecType_H264
        }
        let spec = (settings[AVVideoEncoderSpecificationKey] as? [String: Any]).map { $0 as CFDictionary }
        let supported = encoderProperties(codec, size: size, spec: spec)
        if supported == nil, layer != nil { throw RecorderError.writerRejected("no encoder for this layer now") }
        var out = settings
        if var compression = out[AVVideoCompressionPropertiesKey] as? [String: Any] {
            for key in optionalProperties where supported?.contains(key) != true { compression[key] = nil }
            out[AVVideoCompressionPropertiesKey] = compression
        }
        return out
    }

    /// Video settings for a layer file (R4.2, R5.1). The alpha codec is straight alpha with its own quality.
    private static func layerSettings(_ p: LayerEncoderProfile, size: CGSize, frameRate: Int) -> [String: Any] {
        let keyframes = max(Int(Double(frameRate) * p.keyframeSeconds), 1)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: p.averageBitrate,
            kVTCompressionPropertyKey_DataRateLimits as String: [p.dataRateLimit.bytes, p.dataRateLimit.seconds],
            AVVideoMaxKeyFrameIntervalKey: keyframes,
            AVVideoMaxKeyFrameIntervalDurationKey: p.keyframeSeconds,
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoAllowFrameReorderingKey: p.allowsReordering,
        ]
        let codec: AVVideoCodecType
        switch p.codec {
        case .hevc:
            codec = .hevc
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main_AutoLevel as String
        case .hevcWithAlpha:
            codec = .hevcWithAlpha
            compression[kVTCompressionPropertyKey_TargetQualityForAlpha as String] = p.targetQualityForAlpha
            if p.straightAlpha {
                compression[kVTCompressionPropertyKey_AlphaChannelMode as String] = kVTAlphaChannelMode_StraightAlpha as String
            }
        case .h264:
            codec = .h264
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        return [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true],
            AVVideoCompressionPropertiesKey: compression,
        ]
    }

    /// Starts the session at `time` instead of at the first picture appended. A layer file starts at the
    /// MP4's first frame, so its timestamps equal the MP4's (docs/specs/recording-layers.md R7.1).
    func start(at time: CMTime) {
        guard !finished, startTime == nil, writer.status == .writing else { return }
        if guarded({ writer.startSession(atSourceTime: time) }) { startTime = time }
    }

    /// Whether the input would take a frame now (the layer queues check before they render one).
    var isReady: Bool { !finished && raised == nil && writer.status == .writing && video.isReadyForMoreMediaData }

    /// Whether the sound input would take a block now.
    var isAudioReady: Bool { audio?.isReadyForMoreMediaData ?? true }

    /// Returns false when the frame was not written (and counts it).
    @discardableResult
    func appendVideo(_ frame: CVPixelBuffer, at time: CMTime) -> Bool {
        guard !finished, raised == nil, writer.status == .writing else { return false }
        if !held.isEmpty, let audio { writeHeldSound(audio) }
        if startTime == nil {
            guard guarded({ writer.startSession(atSourceTime: time) }) else { return false }
            startTime = time
        }
        // An earlier timestamp than the last is a clock hiccup; the writer
        // would fail the whole file over it.
        if let last = lastVideoTime, time <= last { videoNotReady += 1; return false }
        var appended = false
        guard video.isReadyForMoreMediaData, guarded({ appended = adaptor.append(frame, withPresentationTime: time) }), appended else {
            videoNotReady += 1
            return false
        }
        lastVideoTime = time
        framesWritten += 1
        return true
    }

    /// Audio before the first video frame is not written: the file starts at
    /// the first picture, and a recording timecode is measured from there.
    func appendAudio(_ buffer: CMSampleBuffer) {
        guard !finished, raised == nil, let audio, let start = startTime, writer.status == .writing else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(buffer)
        // An invalid or non-numeric stamp, or an empty buffer, would make the writer fail the file (R104.5).
        guard pts.isNumeric, CMSampleBufferGetNumSamples(buffer) > 0, pts >= start else { return }
        // A buffer that starts before the last one ended makes the writer fail the whole file
        // (AVFoundation -11800): drop it and count it instead (crash-safe-recording R13).
        if fillsSoundGaps {
            // Behind a long silence the blocks wait their turn, in order.
            if held.count < Self.mostHeld { held.append(buffer) } else { audioNotReady += 1 }
            writeHeldSound(audio)
            return
        }
        if let lastEnd = lastAudioEnd, pts < lastEnd { audioOverlapDropped += 1; return }
        var appended = false
        guard audio.isReadyForMoreMediaData, guarded({ appended = audio.append(buffer) }), appended else { audioNotReady += 1; return }
        noteWritten(buffer, at: pts)
    }

    private func noteWritten(_ buffer: CMSampleBuffer, at pts: CMTime) {
        audioWritten += 1
        let duration = CMSampleBufferGetDuration(buffer)
        lastAudioEnd = duration.isValid && duration > .zero ? pts + duration : pts
    }

    /// A room's file (`SessionRecorder.keepsSoundTrack`): a stretch with no sound (a sleep, a microphone changed) is
    /// written as silence. The encoded track keeps no holes, so without it everything after plays early. This is the
    /// picture's queue too, so only so much silence is written at a time and the rest with the blocks that follow.
    var fillsSoundGaps = false
    private var held: [CMSampleBuffer] = []
    /// Two seconds of silence, in tenths, for each block or picture that comes in: hours are filled in minutes.
    private static let quietPieces = 20
    private static let quietFrames = 4_800
    /// About three minutes of sound waiting.
    private static let mostHeld = 18_000

    /// Writes what is waiting, silence first where there is a gap. False while something is left.
    @discardableResult
    private func writeHeldSound(_ audio: AVAssetWriterInput) -> Bool {
        var pieces = Self.quietPieces
        while let next = held.first {
            let pts = CMSampleBufferGetPresentationTimeStamp(next)
            if let lastEnd = lastAudioEnd {
                if pts < lastEnd { audioOverlapDropped += 1; held.removeFirst(); continue }
                var at = lastEnd
                // Under 50 ms is a stamp's jitter; a track with a hole that small is left as it is.
                if (pts - at).seconds > 0.05 {
                    while at < pts {
                        let frames = min(Self.quietFrames, Int(((pts - at).seconds * AudioMixer.sampleRate).rounded(.down)))
                        guard frames > 0 else { break }
                        guard pieces > 0, ready(audio),
                              let quiet = AudioMixer.sampleBuffer(samples: [Float](repeating: 0, count: frames * 2), at: at),
                              soundAppended(quiet, to: audio) else { return false }
                        pieces -= 1
                        at = at + CMTime(value: Int64(frames), timescale: Int32(AudioMixer.sampleRate))
                        lastAudioEnd = at
                    }
                }
            }
            guard ready(audio) else { return false }
            held.removeFirst()
            if soundAppended(next, to: audio) { noteWritten(next, at: pts) } else { audioNotReady += 1 }
        }
        return true
    }

    private func soundAppended(_ buffer: CMSampleBuffer, to audio: AVAssetWriterInput) -> Bool {
        var appended = false
        return guarded({ appended = audio.append(buffer) }) && appended
    }

    /// The writer is often busy for a few milliseconds; no longer is waited for.
    private func ready(_ audio: AVAssetWriterInput) -> Bool {
        var waited = 0
        while !audio.isReadyForMoreMediaData, waited < 10 { usleep(1_000); waited += 1 }
        return audio.isReadyForMoreMediaData
    }

    /// How long `finish` waits for the writer to close the file before it lets go.
    static let finishTimeout: TimeInterval = 20
    /// How long a retired writer may take before the log says so.
    static let retireWatchdog: TimeInterval = 10

    /// Test seam: stands in for a slow AVFoundation teardown (the harness sets
    /// it; the app never does).
    nonisolated(unsafe) static var testTeardownDelay: TimeInterval = 0

    /// Ends the file. Returns false when the writer had not finished within
    /// `timeout` (the caller carries on: the fragmented MP4 still plays).
    ///
    /// Nothing here can block the caller. Every call into the writer, `endSession` included (with more writers
    /// open than the encoder carries it never returns), runs on a thread of its own, never on Swift's few shared
    /// ones, and all of it is raced against one timer. A writer that never answers is left as it is:
    /// `cancelWriting` would delete the file.
    @discardableResult
    func finish(timeout: TimeInterval = StageEncoder.finishTimeout) async -> Bool {
        guard !finished else { return true }
        finished = true
        guard writer.status == .writing else { return true }
        if startTime == nil {
            Self.tearDownOffQueue(writer, label: "empty recording", log: nil)
            return true
        }
        let closed = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let once = Latch()
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                if once.trip() { cont.resume(returning: false) }
            }
            DispatchQueue(label: "greenroom.encoder.finish", qos: .userInitiated).async { [self] in
                end(until: Date().addingTimeInterval(timeout)) { if once.trip() { cont.resume(returning: true) } }
            }
        }
        if !closed { raised = raised ?? Self.notClosed }
        return closed
    }

    /// Test seam: stands for a writer that answers late, never, or by raising. The app never sets it.
    nonisolated(unsafe) static var testBeforeEnd: ((CGSize) -> Void)?

    private func end(until: Date, done: @escaping () -> Void) {
        let ok = guarded {
            Self.testBeforeEnd?(size)
            video.markAsFinished()   // first: the writer then takes the rest of the sound without waiting for pictures
            if let audio {
                while !held.isEmpty, writer.status == .writing, Date() < until {
                    if !writeHeldSound(audio) { usleep(2_000) }
                }
                held = []
            }
            audio?.markAsFinished()
            if let endTime, let lastVideoTime, endTime > lastVideoTime { writer.endSession(atSourceTime: endTime) }
            writer.finishWriting(completionHandler: done)
        }
        if !ok { done() }
    }

    /// Waits for `work`, at most `seconds`. False: given up; it goes on by itself and nothing waits for it.
    /// `work` must wait by suspending, never by blocking.
    static func within(_ seconds: TimeInterval, _ work: @escaping () async -> Void) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let once = Latch()
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds) {
                if once.trip() { cont.resume(returning: false) }
            }
            Task.detached { await work(); if once.trip() { cont.resume(returning: true) } }
        }
    }

    /// How long a file beside the recording is waited for. The recording itself has `finishTimeout`.
    static let sideTimeout: TimeInterval = 4

    /// Drops the writer without waiting for it. The caller must already have
    /// stopped appending (it owns the encoder on the recorder's queue and is
    /// about to forget it). Safe to call from the recorder's serial queue: the
    /// blocking part happens elsewhere. `keepAlive` is held until the writer is
    /// gone (the clip buffer's ring, which is the writer's delegate).
    func cancel(label: String = "writer", keepAlive: AnyObject? = nil, log: ((String) -> Void)? = nil) {
        finished = true
        Self.tearDownOffQueue(writer, label: label, keepAlive: keepAlive, log: log)
    }

    private static func tearDownOffQueue(_ writer: AVAssetWriter, label: String,
                                         keepAlive: AnyObject? = nil, log: ((String) -> Void)?) {
        let started = Date()
        let latch = Latch()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + retireWatchdog) {
            if latch.trip() {
                log?("The old \(label) is still shutting down after \(Int(retireWatchdog)) s; nothing is waiting on it.")
            }
        }
        DispatchQueue(label: "greenroom.recorder.retire", qos: .utility).async {
            if testTeardownDelay > 0 { Thread.sleep(forTimeInterval: testTeardownDelay) }
            if writer.status == .writing { _ = GRCatch { writer.cancelWriting() } }
            latch.trip()
            let took = Date().timeIntervalSince(started)
            if took > 2 { log?("The old \(label) took \(Int(took.rounded())) s to shut down in the background.") }
            withExtendedLifetime(keepAlive) {}
        }
    }
}

/// Trips once; the first caller learns it was first.
private final class Latch: @unchecked Sendable {
    private let lock = NSLock()
    private var tripped = false
    @discardableResult func trip() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if tripped { return false }
        tripped = true
        return true
    }
}

