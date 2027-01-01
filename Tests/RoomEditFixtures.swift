import AVFoundation
import XCTest

/// Made-up recordings for the editor's tests: a small picture and sound that go on and off together.
enum RoomEditFixtures {
    static let size = (width: 160, height: 90)

    /// A 30 fps clip, black with no sound, except during `on`: white, with a tone.
    static func clip(_ url: URL, seconds: Double, on: [ClosedRange<Double>]) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
        let pictures = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
        let rate = 48_000.0
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000])
        writer.add(video)
        writer.add(audio)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        // Read once and kept: asking the writer for it again at every picture crashed on a busy Mac (1 Jan).
        let pool = try XCTUnwrap(pictures.pixelBufferPool)
        let frames = Int((seconds * 30).rounded()), samples = Int(seconds * rate), block = 4_800
        var frame = 0, sample = 0
        var format: CMAudioFormatDescription?
        var basic = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &basic, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        func isOn(_ t: Double) -> Bool { on.contains { t >= $0.lowerBound - 0.000001 && t < $0.upperBound - 0.000001 } }
        while frame < frames || sample < samples {
            var moved = false
            if frame < frames, video.isReadyForMoreMediaData {
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                CVPixelBufferLockBaseAddress(buffer!, [])
                memset(CVPixelBufferGetBaseAddress(buffer!)!, isOn(Double(frame) / 30) ? 235 : 16,
                       CVPixelBufferGetBytesPerRow(buffer!) * CVPixelBufferGetHeight(buffer!))
                CVPixelBufferUnlockBaseAddress(buffer!, [])
                pictures.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
                frame += 1
                moved = true
                if frame == frames { video.markAsFinished() }
            }
            if sample < samples, audio.isReadyForMoreMediaData {
                let count = min(block, samples - sample)
                var values = (0..<count).map { i -> Float in
                    let t = Double(sample + i) / rate
                    return isOn(t) ? Float(sin(t * 440 * 2 * .pi) * 0.5) : 0
                }
                var data: CMBlockBuffer?
                CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 4, blockAllocator: nil,
                                                   customBlockSource: nil, offsetToData: 0, dataLength: count * 4,
                                                   flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &data)
                CMBlockBufferReplaceDataBytes(with: &values, blockBuffer: data!, offsetIntoDestination: 0, dataLength: count * 4)
                var out: CMSampleBuffer?
                CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                    allocator: nil, dataBuffer: data!, formatDescription: format!, sampleCount: count,
                    presentationTimeStamp: CMTime(value: CMTimeValue(sample), timescale: CMTimeScale(rate)),
                    packetDescriptions: nil, sampleBufferOut: &out)
                audio.append(out!)
                sample += count
                moved = true
                if sample >= samples { audio.markAsFinished() }
            }
            if !moved { try await Task.sleep(nanoseconds: 2_000_000) }
        }
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    /// A recording in a folder of its own, its words already written (nothing is ever transcribed here).
    static func take(from clip: URL, in folder: URL, words: [RoomEditWord] = []) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let take = folder.appendingPathComponent("Take.mp4")
        try FileManager.default.copyItem(at: clip, to: take)
        RoomEditWordsFile(words: words, verbatim: true).save(for: take)
        return take
    }

    @MainActor static func settle(_ model: RoomEditModel) async throws {
        let started = Date()
        while model.working > 0 {
            if Date().timeIntervalSince(started) > 20 { return XCTFail("still working") }
            try await Task.sleep(nanoseconds: 3_000_000)
        }
    }
}
