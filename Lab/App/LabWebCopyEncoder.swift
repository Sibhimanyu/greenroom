//
//  LabWebCopyEncoder.swift
//
//  One web copy (docs/specs/lab-web.md LW4): a Lab layer (HEVC) as H.264 with its `moov` first, at a steady 30 frames
//  a second from the take's zero to its end, with the machine's sound as AAC when it is given one. The picture on
//  screen at a moment is the layer's last one by then; before its first and after its end there is black. Hardware
//  encoding. Writes exactly the file it is told to; `LabWebCopies` gives it a temporary name. Stops when cancelled.
//
import AVFoundation
import CoreMedia
import CoreVideo
import VideoToolbox

enum LabWebCopyEncoder {
    struct Video {
        var url: URL
        var kind: LabWebCopyRules.Kind
        /// Seconds after the take's zero at which the layer file's own zero is (`LayerTrackInfo.startOffset`).
        var startOffset: Double = 0
    }

    struct Failure: LocalizedError {
        var reason: String
        var errorDescription: String? { reason }
        init(_ reason: String) { self.reason = reason }
    }

    static func encode(_ video: Video, sound: URL?, seconds: Double, to out: URL, progress: (Double) -> Void) async throws {
        let source = try await VideoSource.open(video)
        let size = source.size
        let audio = try await sound.asyncMap { try await AudioSource.open($0, seconds: seconds) }

        let writer = try AVAssetWriter(outputURL: out, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true   // the `moov` first
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: LabWebCopyRules.bitrate(video.kind, size: size),
                kVTCompressionPropertyKey_DataRateLimits as String: [LabWebCopyRules.peakBitrate(video.kind) / 8, 1],
                AVVideoMaxKeyFrameIntervalDurationKey: LabWebCopyRules.keyframeSeconds,
                AVVideoMaxKeyFrameIntervalKey: Int(LabWebCopyRules.keyframeSeconds) * LabWebCopyRules.frameRate,
                AVVideoExpectedSourceFrameRateKey: LabWebCopyRules.frameRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ])
        picture.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: picture, sourcePixelBufferAttributes: nil)
        writer.add(picture)

        var voice: AVAssetWriterInput?
        if audio != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: LabWebCopyRules.sampleRate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: LabWebCopyRules.audioBitrate,
            ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            voice = input
        }

        var finished = false
        defer {
            source.reader.cancelReading()
            audio?.reader.cancelReading()
            if !finished {
                if writer.status == .writing { _ = GRCatch { writer.cancelWriting() } }
                try? FileManager.default.removeItem(at: out)
            }
        }
        var started = false
        guard GRCatch({ started = writer.startWriting() }) == nil, started else { throw Failure(writer.error?.localizedDescription ?? "the web copy could not be started") }
        if GRCatch({ writer.startSession(atSourceTime: .zero) }) != nil { throw Failure("the web copy could not be started") }

        let count = LabWebCopyRules.frameCount(seconds: seconds)
        let black = try blackBuffer(size)
        var frame = 0
        var pictureDone = false, voiceDone = voice == nil
        while !pictureDone || !voiceDone {
            try Task.checkCancellation()
            var moved = false
            if !pictureDone, picture.isReadyForMoreMediaData {
                let t = Double(frame) / Double(LabWebCopyRules.frameRate)
                let buffer = try source.picture(at: t) ?? black
                var added = false
                let raised = GRCatch { added = adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: Int32(LabWebCopyRules.frameRate))) }
                guard raised == nil, added else {
                    throw Failure(writer.error?.localizedDescription ?? "a picture could not be written")
                }
                frame += 1
                moved = true
                if frame % LabWebCopyRules.frameRate == 0 { progress(Double(frame) / Double(count)) }
                if frame >= count { _ = GRCatch { picture.markAsFinished() }; pictureDone = true }
            }
            if !voiceDone, let voice, let audio, voice.isReadyForMoreMediaData {
                if let block = try audio.next() {
                    var added = false
                    guard GRCatch({ added = voice.append(block) }) == nil, added else { throw Failure(writer.error?.localizedDescription ?? "the sound could not be written") }
                } else {
                    _ = GRCatch { voice.markAsFinished() }; voiceDone = true
                }
                moved = true
            }
            if writer.status == .failed { throw Failure(writer.error?.localizedDescription ?? "the web copy stopped") }
            if !moved { try await Task.sleep(nanoseconds: 2_000_000) }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            if GRCatch({
                writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600_000))
                writer.finishWriting { c.resume() }
            }) != nil { c.resume() }
        }
        guard writer.status == .completed else { throw Failure(writer.error?.localizedDescription ?? "the web copy did not close") }
        finished = true
        progress(1)
    }

    // MARK: The layer

    private final class VideoSource {
        let reader: AVAssetReader
        let size: LabWebCopyRules.Size
        private let output: AVAssetReaderTrackOutput
        private let startOffset: Double
        /// Where the layer's last picture ends, on the take's clock.
        private let end: Double
        private var current: CVPixelBuffer?
        private var upcoming: (time: Double, buffer: CVPixelBuffer)?
        private let halfFrame = 0.5 / Double(LabWebCopyRules.frameRate)

        private init(reader: AVAssetReader, output: AVAssetReaderTrackOutput, size: LabWebCopyRules.Size, startOffset: Double, end: Double) {
            self.reader = reader; self.output = output; self.size = size; self.startOffset = startOffset; self.end = end
        }

        static func open(_ video: Video) async throws -> VideoSource {
            let asset = AVURLAsset(url: video.url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure("\(video.url.lastPathComponent) has no picture") }
            let (natural, range) = try await track.load(.naturalSize, .timeRange)
            let size = LabWebCopyRules.size(sourceWidth: Int(natural.width.rounded()), sourceHeight: Int(natural.height.rounded()),
                                            maxWidth: video.kind == .screen ? LabWebCopyRules.screenMaxWidth : LabWebCopyRules.cameraMaxWidth)
            let reader = try AVAssetReader(asset: asset)
            // The decoder scales. A camera with the person in its alpha has nothing (black) under what is transparent.
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: size.width,
                kCVPixelBufferHeightKey as String: size.height,
            ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw Failure("\(video.url.lastPathComponent) cannot be read") }
            reader.add(output)
            guard reader.startReading() else { throw Failure(reader.error?.localizedDescription ?? "\(video.url.lastPathComponent) cannot be read") }
            let source = VideoSource(reader: reader, output: output, size: size, startOffset: video.startOffset,
                                     end: video.startOffset + range.end.seconds)
            // A file whose first picture is late says so with an empty edit; a time before it is black.
            let first = await LabVideoStart.firstPicture(of: track, in: asset).seconds + video.startOffset
            source.upcoming = try source.read().map { (max($0.time, first), $0.buffer) }
            guard source.upcoming != nil else { throw Failure("\(video.url.lastPathComponent) has no picture") }
            return source
        }

        private func read() throws -> (time: Double, buffer: CVPixelBuffer)? {
            while let sample = output.copyNextSampleBuffer() {
                let time = CMSampleBufferGetOutputPresentationTimeStamp(sample)
                guard time.isNumeric, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                return (time.seconds + startOffset, buffer)
            }
            if reader.status == .failed { throw Failure(reader.error?.localizedDescription ?? "the recording could not be read to its end") }
            return nil
        }

        /// The picture on screen at `t`; nil where the layer has none. `t` only goes forward.
        func picture(at t: Double) throws -> CVPixelBuffer? {
            while let next = upcoming, next.time <= t + halfFrame {
                current = next.buffer
                upcoming = try read()
            }
            if upcoming == nil, t >= end + LabWebCopyRules.holdAtEndSeconds { return nil }
            return current
        }
    }

    private static func blackBuffer(_ size: LabWebCopyRules.Size) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &made)
        guard let buffer = made else { throw Failure("there was no memory for a picture") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for (plane, value) in [(0, Int32(16)), (1, Int32(128))] {
            if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) {
                memset(base, value, CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane))
            }
        }
        return buffer
    }

    // MARK: The sound

    /// A sound file laid on the take's clock: silence where it has none, cut or filled to the take's length.
    private final class AudioSource {
        let reader: AVAssetReader
        private let output: AVAssetReaderTrackOutput
        private let total: Int
        private var cursor = 0
        /// Decoded samples (interleaved stereo) not yet written, and the frame of the take they start at.
        private var pending: [Float] = []
        private var pendingAt = 0
        private var ended = false
        private static let blockFrames = LabWebCopyRules.sampleRate / 10

        private init(reader: AVAssetReader, output: AVAssetReaderTrackOutput, total: Int) {
            self.reader = reader; self.output = output; self.total = total
        }

        static func open(_ url: URL, seconds: Double) async throws -> AudioSource {
            let (reader, output) = try await LabWebCopyEncoder.pcmReader(url)
            return AudioSource(reader: reader, output: output, total: Int((seconds * Double(LabWebCopyRules.sampleRate)).rounded()))
        }

        func next() throws -> CMSampleBuffer? {
            guard cursor < total else { return nil }
            let count = min(Self.blockFrames, total - cursor)
            var block = [Float](repeating: 0, count: count * 2)
            while true {
                if pending.isEmpty {
                    guard !ended, let sample = output.copyNextSampleBuffer() else {
                        if !ended, reader.status == .failed { throw Failure(reader.error?.localizedDescription ?? "the sound could not be read") }
                        ended = true
                        break
                    }
                    let time = CMSampleBufferGetOutputPresentationTimeStamp(sample)
                    guard time.isNumeric else { continue }
                    pending = LabWebCopyEncoder.floats(sample)
                    pendingAt = Int((time.seconds * Double(LabWebCopyRules.sampleRate)).rounded())
                }
                if pendingAt >= cursor + count { break }
                let skip = max(0, cursor - pendingAt), at = max(0, pendingAt - cursor)
                let frames = max(0, min(pending.count / 2 - skip, count - at))
                for i in 0..<(frames * 2) { block[at * 2 + i] = pending[skip * 2 + i] }
                let used = skip + frames
                if used >= pending.count / 2 { pending = [] } else { pending.removeFirst(used * 2); pendingAt += used; break }
            }
            guard let buffer = LabWebCopyEncoder.stereoBuffer(block, atFrame: cursor) else { throw Failure("the sound could not be prepared") }
            cursor += count
            return buffer
        }
    }

    private static func pcmReader(_ url: URL) async throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure("\(url.lastPathComponent) has no sound") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: LabWebCopyRules.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure("\(url.lastPathComponent) cannot be read") }
        reader.add(output)
        guard reader.startReading() else { throw Failure(reader.error?.localizedDescription ?? "\(url.lastPathComponent) cannot be read") }
        return (reader, output)
    }

    private static func floats(_ sample: CMSampleBuffer) -> [Float] {
        guard let data = CMSampleBufferGetDataBuffer(sample) else { return [] }
        var out = [Float](repeating: 0, count: CMBlockBufferGetDataLength(data) / 4)
        out.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { _ = CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: raw.count, destination: base) }
        }
        return out
    }

    private static func stereoBuffer(_ samples: [Float], atFrame frame: Int) -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(LabWebCopyRules.sampleRate), mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
                                               mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                             magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr, let format else { return nil }
        let bytes = samples.count * 4
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block else { return nil }
        guard samples.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }) == noErr
        else { return nil }
        var out: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: samples.count / 2,
            presentationTimeStamp: CMTime(value: Int64(frame), timescale: Int32(LabWebCopyRules.sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &out)
        return status == noErr ? out : nil
    }

    // MARK: What a file holds

    /// Seconds after the take's zero at which a voice file starts: the empty stretch its track opens with. A file
    /// `TakeVoices` or `LabSoundWriter` wrote starts at zero (they pad silence), so this is 0 for them.
    static func startOffset(of url: URL) async -> Double? {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first,
              let (segments, range) = try? await track.load(.segments, .timeRange) else { return nil }
        let first = segments.first { !$0.isEmpty }?.timeMapping.target.start ?? range.start
        return first.isNumeric ? max(0, first.seconds) : 0
    }

    /// Where a file's longest track ends; nil when it cannot be read.
    static func length(of url: URL) async -> Double? {
        guard let tracks = try? await AVURLAsset(url: url).load(.tracks) else { return nil }
        var longest: Double?
        for track in tracks {
            if let range = try? await track.load(.timeRange), range.end.isNumeric { longest = max(longest ?? 0, range.end.seconds) }
        }
        return longest
    }

    /// True when nothing in the file is louder than `VoiceRules.silencePeak`.
    static func isSilent(_ url: URL) async throws -> Bool {
        let (reader, output) = try await pcmReader(url)
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            if floats(sample).contains(where: { abs($0) >= VoiceRules.silencePeak }) { return false }
        }
        if reader.status == .failed { throw Failure(reader.error?.localizedDescription ?? "the sound could not be read") }
        return true
    }

    /// True when a camera layer never held a picture: a machine with no camera still gets a file of empty frames.
    static func isBlank(_ url: URL) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return true }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 36,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure("\(url.lastPathComponent) cannot be read") }
        reader.add(output)
        guard reader.startReading() else { throw Failure(reader.error?.localizedDescription ?? "\(url.lastPathComponent) cannot be read") }
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self) else { continue }
            let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            for y in 0..<CVPixelBufferGetHeightOfPlane(buffer, 0) {
                // Video black is 16.
                for x in 0..<CVPixelBufferGetWidthOfPlane(buffer, 0) where base[y * row + x] > 24 { return false }
            }
        }
        if reader.status == .failed { throw Failure(reader.error?.localizedDescription ?? "the camera could not be read") }
        return true
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async throws -> T) async rethrows -> T? {
        switch self {
        case .none: return nil
        case .some(let value): return try await transform(value)
        }
    }
}
