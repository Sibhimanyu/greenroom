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
        case stalled

        var errorDescription: String? {
            switch self {
            case .noVideoTrack(let name): return "\(name) has no video track."
            case .nothingToExport: return "Everything is cut away. There is nothing to export."
            case .sessionFailed: return "Could not create the export session."
            case .stalled: return "Saving stopped moving, so it was ended. Try again."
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
                       stallLimit: TimeInterval = 30,
                       firstStallLimit: TimeInterval = 10,
                       // For the tests: a read that hangs, and each reader to see that it is let go.
                       read: @escaping @Sendable (AVAssetReaderOutput) -> CMSampleBuffer? = { $0.copyNextSampleBuffer() },
                       opened: @escaping @Sendable (AVAssetReader) -> Void = { _ in },
                       onProgress: @escaping (Double) -> Void) async throws {
        // A save in which nothing moves is thrown away and made once more, with a new reader and writer; the first time it is
        // given up sooner. Each try writes a file of its own, so a try that was given up on can never touch the next one's.
        let progress = ExportProgress(onProgress)
        try? FileManager.default.removeItem(at: outputURL)
        for (number, limit) in [min(firstStallLimit, stallLimit), stallLimit].enumerated() {
            try Task.checkCancellation()
            let part = outputURL.deletingLastPathComponent().appendingPathComponent(
                ".export-\(UUID().uuidString.prefix(8)).\(outputURL.pathExtension)")   // short: the asked-for name may be long
            defer { try? FileManager.default.removeItem(at: part) }
            do {
                // The second try reads the other way, with one reader from end to end: each way hangs where the other does not.
                try await attempt(asset: asset, videoComposition: videoComposition, audioMix: audioMix, audioPitch: audioPitch,
                                  splitAtJumps: number == 0, to: part, fileType: fileType, hevc: hevc, maxHeight: maxHeight, stallLimit: limit,
                                  read: read, opened: opened, onProgress: { progress.report($0) })
                try? FileManager.default.removeItem(at: outputURL)
                try FileManager.default.moveItem(at: part, to: outputURL)
                return
            } catch is Stalled {
                NSLog("Export: nothing moved for %.1f s (try %d of 2).", limit, number + 1)
            }
        }
        throw ExportError.stalled
    }

    /// Nothing was read or written for the whole limit: worth one more try.
    private struct Stalled: Error {}

    private static func attempt(asset: AVAsset,
                                videoComposition: AVVideoComposition?,
                                audioMix: AVAudioMix?,
                                audioPitch: AVAudioTimePitchAlgorithm,
                                splitAtJumps: Bool,
                                to outputURL: URL,
                                fileType: AVFileType,
                                hevc: Bool,
                                maxHeight: Int?,
                                stallLimit: TimeInterval,
                                read: @escaping @Sendable (AVAssetReaderOutput) -> CMSampleBuffer?,
                                opened: @escaping @Sendable (AVAssetReader) -> Void,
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

        @Sendable func videoOutput() -> AVAssetReaderOutput {
            let output: AVAssetReaderOutput
            if let videoComposition {
                // BGRA here: Core Image handler compositions render in RGB.
                let compositionOutput = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks,
                                                                            videoSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                ])
                compositionOutput.videoComposition = videoComposition
                output = compositionOutput
            } else {
                // No composition: stay in the decoder's native 4:2:0 so neither
                // the decoder nor the encoder pays for an RGB round-trip.
                output = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                ])
            }
            output.alwaysCopiesSampleData = false
            return output
        }

        // One reader for each stretch of the picture between its jumps: see `ExportVideoSource`.
        var stretches = [CMTimeRange(start: .zero, duration: .positiveInfinity)]
        if splitAtJumps, videoComposition != nil, asset is AVComposition {
            var segments: [[AVAssetTrackSegment]] = []
            for track in videoTracks { segments.append(try await track.load(.segments)) }
            stretches = ExportVideoSource.stretches(of: segments)
        }
        let inStretches = stretches.count > 1

        // The sound has a reader of its own when the picture is read in stretches; otherwise one reader reads both.
        let reader = inStretches && audioTracks.isEmpty ? nil : try AVAssetReader(asset: asset)
        if let reader { opened(reader) }
        // A composition that times its own frames does so on a grid of `frameDuration`; one that follows the source has none.
        let grid = videoComposition.flatMap { $0.sourceTrackIDForFrameTiming == kCMPersistentTrackID_Invalid ? $0.frameDuration : nil }
        let video = ExportVideoSource(stretches: stretches, grid: grid, shared: inStretches ? nil : reader) { range, shared in
            let videoReader = try shared ?? AVAssetReader(asset: asset)
            let output = videoOutput()
            videoReader.add(output)
            if let range { videoReader.timeRange = range }
            if shared == nil { opened(videoReader) }
            return (videoReader, output)
        }
        try video.prepare()

        var audioOutput: AVAssetReaderAudioMixOutput?
        if let reader, !audioTracks.isEmpty {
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
        if let reader, !reader.startReading() {
            throw reader.error ?? ExportError.sessionFailed
        }
        do {
            try video.start()
        } catch {
            reader?.cancelReading()
            throw error
        }
        guard writer.startWriting() else {
            reader?.cancelReading()
            video.cancel()
            throw writer.error ?? ExportError.sessionFailed
        }
        writer.startSession(atSourceTime: .zero)

        let readerBox = Box(reader)
        let writerBox = Box(writer)
        let stop = ExportStop()
        let moved = ExportClock()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let group = DispatchGroup()

                let videoQueue = DispatchQueue(label: "export.video")
                let videoPair = Box(videoInput)
                let scalerBox = Box(scaler)
                let pictures = ExportPump<CMSampleBuffer>(
                    group: group, stop: stop,
                    ready: { videoPair.value.isReadyForMoreMediaData },
                    next: {
                        let sample = video.next(read)
                        moved.moved()
                        return sample
                    },
                    append: { sample in
                        defer { moved.moved() }
                        guard videoPair.value.append(scalerBox.value?.scaled(sample) ?? sample) else { return false }
                        if duration > 0 {
                            onProgress(min(0.98, CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration))
                        }
                        return true
                    },
                    finish: { if writerBox.value.status == .writing { videoPair.value.markAsFinished() } })
                videoInput.requestMediaDataWhenReady(on: videoQueue) { pictures.drain() }
                pictures.arm(on: videoQueue)

                if let audioOutput, let audioInput {
                    let audioQueue = DispatchQueue(label: "export.audio")
                    let audioPair = Box((audioOutput, audioInput))
                    let audio = ExportPump<CMSampleBuffer>(
                        group: group, stop: stop,
                        ready: { audioPair.value.1.isReadyForMoreMediaData },
                        next: {
                            let sample = read(audioPair.value.0)
                            moved.moved()
                            return sample
                        },
                        append: { sample in
                            defer { moved.moved() }
                            return audioPair.value.1.append(sample)
                        },
                        finish: { if writerBox.value.status == .writing { audioPair.value.1.markAsFinished() } })
                    audioInput.requestMediaDataWhenReady(on: audioQueue) { audio.drain() }
                    audio.arm(on: audioQueue)
                }

                // A writer that fails (a full disk) may never ask for data again, and a read can hang inside
                // AVFoundation: watch for both, so the export always ends.
                let finishQueue = DispatchQueue(label: "export.finish")
                ExportWatch.wait(for: group, on: finishQueue, stop: stop, moved: moved, limit: stallLimit,
                                 failed: { writerBox.value.status == .failed }) { end in
                    let writer = writerBox.value
                    let stopped = stop.isStopped
                    stop.release()
                    switch end {
                    case .stalled, .stuck:
                        // A pump is still inside AVFoundation: the continuation does not wait for it. The half-made
                        // file goes with its scratch folder.
                        continuation.resume(throwing: stop.isCancelled ? CancellationError()
                            : end == .stalled ? Stalled() : writer.error ?? ExportError.stalled)
                        // Cancelling the reader lets a hung read return: its pump then ends, and with the writer
                        // cancelled too nothing holds the recording. A read that never returns keeps its own.
                        DispatchQueue.global(qos: .utility).async {
                            readerBox.value?.cancelReading()
                            video.cancel()
                            if group.wait(timeout: .now() + 10) == .success, writerBox.value.status == .writing {
                                writerBox.value.cancelWriting()
                            }
                        }
                        return
                    case .finished:
                        break
                    }
                    // Cancel, or a failed read or write: nothing of the half-made file is kept.
                    let readFailed = readerBox.value?.status == .failed || video.error != nil
                    if stop.isCancelled || stopped || readFailed || writer.status == .failed {
                        let error: Error = stop.isCancelled ? CancellationError()
                            : writer.error ?? video.error ?? readerBox.value?.error ?? ExportError.sessionFailed
                        readerBox.value?.cancelReading()
                        video.cancel()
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

// MARK: - Reading the picture

/// The picture, read a stretch at a time, each with a reader of its own. AVFoundation's `copyNextSampleBuffer` can hang for
/// good either way it is asked to read a video composition over a joined-up track (seen 2026-12-25), so neither is safe alone:
/// - One reader running across a jump (a cut or a join; not a change of speed alone) hung at about one read in ten; readers that
///   crossed none never did, in thousands.
/// - A reader that STARTS inside a held last picture (a sliver of a layer file stretched over the time the file does not
///   cover) hangs every time. So the stretches follow the jumps of the picture's first track, where every cut and join is,
///   not those of the layers, and none begins inside a held picture.
/// The engine reads by stretches first and, if nothing moves, with one reader.
final class ExportVideoSource: @unchecked Sendable {
    typealias Open = (CMTimeRange?, AVAssetReader?) throws -> (AVAssetReader, AVAssetReaderOutput)

    private let stretches: [CMTimeRange]
    private let open: Open
    private let grid: CMTime?
    private let lock = NSLock()
    private var shared: AVAssetReader?
    private var reader: AVAssetReader?
    private var cancelled = false
    private var failure: Error?
    /// Only touched by the caller of `next`.
    private var output: AVAssetReaderOutput?
    private var index = 0
    private var last = CMTime.negativeInfinity
    private var starting = false
    private var ahead: CMSampleBuffer?

    /// Why a read stopped before the end.
    var error: Error? { lock.lock(); defer { lock.unlock() }; return failure }

    /// `shared` is a reader that is started by the caller (it reads the sound too); only for a single stretch.
    init(stretches: [CMTimeRange], grid: CMTime?, shared: AVAssetReader?, open: @escaping Open) {
        self.grid = grid
        self.stretches = stretches
        self.shared = shared
        self.open = open
    }

    /// A new stretch wherever the first track's next segment does not take up the recording where the one before left it. A
    /// change of speed alone is no jump (a reader of its own there would add a frame). A place inside another track's held
    /// picture is left unsplit: a reader cannot start there.
    static func stretches(of tracks: [[AVAssetTrackSegment]]) -> [CMTimeRange] {
        let held = tracks.flatMap { $0 }.filter { segment in
            let map = segment.timeMapping
            return !segment.isEmpty && map.source.duration.seconds <= 1.0 / 30 + 0.001 && map.target.duration > map.source.duration
        }.map(\.timeMapping.target)
        var starts = [CMTime.zero]
        let picture = tracks.first ?? []
        for (a, b) in zip(picture, picture.dropFirst()) {
            let (one, two) = (a.timeMapping, b.timeMapping)
            // Within a millisecond: a speed change rounds where it splits.
            let carriesOn = !a.isEmpty && !b.isEmpty && abs((two.source.start - one.source.end).seconds) < 0.001
            let jump = two.target.start
            if !carriesOn, jump > starts[starts.count - 1], !held.contains(where: { $0.start < jump && jump < $0.end }) {
                starts.append(jump)
            }
        }
        return starts.indices.map { i in
            i + 1 < starts.count ? CMTimeRange(start: starts[i], end: starts[i + 1])
                : CMTimeRange(start: starts[i], duration: .positiveInfinity)
        }
    }

    /// Makes the first stretch's reader, before anything is started.
    func prepare() throws {
        let (reader, output) = try open(stretches.count > 1 ? stretches[0] : nil, shared)
        lock.lock(); self.reader = reader; lock.unlock()
        self.output = output
    }

    func start() throws {
        guard let reader, reader !== shared else { return }
        if !reader.startReading() { throw reader.error ?? FastExportEngine.ExportError.sessionFailed }
    }

    /// The next frame, or nil at the end (and when a read failed: see `error`).
    func next(_ read: (AVAssetReaderOutput) -> CMSampleBuffer?) -> CMSampleBuffer? {
        while let output {
            var found = ahead
            ahead = nil
            if found == nil { found = read(output) }
            if starting, let first = found {
                starting = false
                found = onGrid(first, read: { read(output) })
                if found == nil { continue }
            }
            if let sample = found {
                // Never a step back, or two frames at one time.
                let time = CMSampleBufferGetPresentationTimeStamp(sample)
                if time.isValid {
                    if time <= last { continue }
                    last = time
                }
                return sample
            }
            lock.lock(); let ended = reader; let stop = cancelled; lock.unlock()
            if ended?.status == .failed { fail(ended?.error); break }
            index += 1
            if stop || index >= stretches.count { break }
            do {
                let (next, nextOutput) = try open(stretches[index], nil)
                lock.lock()
                reader = next
                let stop = cancelled
                lock.unlock()
                if stop { break }
                if !next.startReading() { fail(next.error); break }
                self.output = nextOutput
                starting = true
            } catch {
                fail(error)
                break
            }
        }
        output = nil
        return nil
    }

    /// A reader that starts between two frames of the grid gives a frame there, which one reader from end to end never
    /// does. It moves on to the next place on the grid, and gives way to the frame the reader has for that place.
    private func onGrid(_ first: CMSampleBuffer, read: () -> CMSampleBuffer?) -> CMSampleBuffer? {
        guard let grid, grid.isNumeric, grid > .zero else { return first }
        let time = CMSampleBufferGetPresentationTimeStamp(first)
        let frames = time.seconds / grid.seconds
        guard abs(frames - frames.rounded()) * grid.seconds > 0.0005 else { return first }
        let place = CMTimeMultiply(grid, multiplier: Int32(frames.rounded(.up)))
        let following = read()
        if let following, CMSampleBufferGetPresentationTimeStamp(following).seconds <= place.seconds + 0.0005 { return following }
        ahead = following
        // Past the stretch's end: the frame belongs to the next one.
        if index < stretches.count - 1, place >= stretches[index].end { return nil }
        var timing = CMSampleTimingInfo(duration: grid, presentationTimeStamp: place, decodeTimeStamp: .invalid)
        var moved: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: first, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &moved)
        return moved ?? first
    }

    private func fail(_ error: Error?) {
        lock.lock(); failure = error ?? FastExportEngine.ExportError.sessionFailed; lock.unlock()
    }

    /// Safe from any thread, and lets a hung read return.
    func cancel() {
        lock.lock()
        cancelled = true
        let now = reader
        lock.unlock()
        now?.cancelReading()
    }
}

/// Progress over both tries: it never goes back.
final class ExportProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var best = -1.0
    private let show: (Double) -> Void

    init(_ show: @escaping (Double) -> Void) { self.show = show }

    func report(_ value: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard value > best else { return }
        best = value
        show(value)
    }
}

// MARK: - Stalls

/// When a sample was last read or written.
final class ExportClock: @unchecked Sendable {
    private let lock = NSLock()
    private var last = DispatchTime.now().uptimeNanoseconds

    func moved() { lock.lock(); last = DispatchTime.now().uptimeNanoseconds; lock.unlock() }
    /// Seconds since something moved. Time the Mac slept does not count.
    var idle: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return Double(DispatchTime.now().uptimeNanoseconds &- last) / 1e9
    }
}

/// Waits for every pump to end, and does not wait for ever: a pump that hangs inside a read never ends.
enum ExportWatch {
    enum End: Equatable {
        /// Every track ended.
        case finished
        /// Nothing was read or written for the whole limit.
        case stalled
        /// Cancelled or failed, and a pump did not end.
        case stuck
    }

    /// `then` is called once, on `queue`. A slow export that moves is never ended.
    static func wait(for group: DispatchGroup, on queue: DispatchQueue, stop: ExportStop, moved: ExportClock,
                     limit: TimeInterval, grace: TimeInterval = 1, every: TimeInterval = 0.2,
                     failed: @escaping () -> Bool, then: @escaping (End) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        var over = false            // only touched on `queue`
        // Let go once called: what it holds is the recording, and the group may never let go of us.
        var answer: ((End) -> Void)? = then
        var stoppedAt: DispatchTime?
        func end(_ how: End) {
            guard !over else { return }
            over = true
            timer.cancel()
            let call = answer
            answer = nil
            call?(how)
        }
        moved.moved()
        timer.schedule(deadline: .now() + every, repeating: every)
        timer.setEventHandler {
            if failed() { stop.stop() }
            if stop.isStopped {
                let since = stoppedAt ?? .now()
                stoppedAt = since
                if Double(DispatchTime.now().uptimeNanoseconds - since.uptimeNanoseconds) / 1e9 >= grace { end(.stuck) }
            } else if moved.idle >= limit {
                stop.stop()
                end(.stalled)
            }
        }
        // A cancel is answered at once, not at the next tick.
        stop.onStop { queue.asyncAfter(deadline: .now() + grace) { end(.stuck) } }
        group.notify(queue: queue) { end(.finished) }
        timer.resume()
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
