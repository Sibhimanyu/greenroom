import AVFoundation
import XCTest

/// The edit composition with separate voices: one track per voice, every kept
/// piece applied to each identically, and the video's start offset honoured.
/// Spec: editor-voice-tracks R3, R4.
final class EditCompositionVoicesTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EditCompositionVoicesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    /// A small H.264 clip whose first frame sits at `start` seconds.
    private func makeClip(seconds: Double, start: Double = 0, withSound: Bool = false) async throws -> URL {
        let url = directory.appendingPathComponent("clip-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<Int(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            adaptor.append(buffer!, withPresentationTime: CMTime(seconds: start + Double(frame) / 30,
                                                                 preferredTimescale: 600))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    /// A clip whose first video sample sits `by` seconds in (an empty edit before it),
    /// as an MP4 with an offset would: a passthrough export of a composition with a gap.
    private func makeLateClip(seconds: Double, by: Double) async throws -> URL {
        let plain = try await makeClip(seconds: seconds)
        let asset = AVURLAsset(url: plain)
        let composition = AVMutableComposition()
        let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video,
                                                              preferredTrackID: kCMPersistentTrackID_Invalid))
        let source = try await asset.loadTracks(withMediaType: .video)[0]
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)),
                                  of: source, at: CMTime(seconds: by, preferredTimescale: 600))
        let session = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        let url = directory.appendingPathComponent("late-\(UUID().uuidString).mp4")
        try await session.export(to: url, as: .mp4)
        return url
    }

    /// A mono 48 kHz AAC tone of `seconds`.
    private func makeVoice(seconds: Double, hz: Double = 440) async throws -> URL {
        let url = directory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var format: CMAudioFormatDescription?
        var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4,
            mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                       formatDescriptionOut: &format)
        let total = Int(seconds * 48_000)
        var written = 0
        while written < total {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            let n = min(4800, total - written)
            let samples = (0..<n).map { Float(sin(2 * Double.pi * hz * Double(written + $0) / 48_000)) * 0.3 }
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 4,
                blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 4,
                flags: 0, blockBufferOut: &block)
            samples.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!,
                                                                          offsetIntoDestination: 0, dataLength: n * 4) }
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!,
                formatDescription: format!, sampleCount: n,
                presentationTimeStamp: CMTime(value: CMTimeValue(written), timescale: 48_000),
                packetDescriptions: nil, sampleBufferOut: &sample)
            input.append(sample!)
            written += n
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    /// The non-empty stretches of a composition track: where they land, where they read.
    private func stretches(_ track: AVCompositionTrack) -> [(at: Double, from: Double, length: Double)] {
        track.segments.filter { !$0.isEmpty }.map {
            (at: $0.timeMapping.target.start.seconds, from: $0.timeMapping.source.start.seconds,
             length: $0.timeMapping.target.duration.seconds)
        }
    }

    func testEveryVoiceGetsTheSameCutsAsTheVideo() async throws {
        // Spec: editor-voice-tracks R3.1, R3.2
        let clip = try await makeClip(seconds: 10)
        let a = try await makeVoice(seconds: 10)
        let b = try await makeVoice(seconds: 10, hz: 220)
        let segment = EditSegment(id: UUID(), url: clip, fileDuration: 10, srcStart: 0, srcEnd: 10)
        let timeline = EditSequence(segments: [segment]).timeline(cuts: [(4, 6)])
        let built = try await EditComposition.build(urls: [clip], pieces: timeline.pieces, voices: [a, b])

        XCTAssertEqual(built.voiceTracks.count, 2)
        // The clip's own sound is left out: only the two voices are audio tracks.
        XCTAssertEqual(built.composition.tracks(withMediaType: .audio).count, 2)
        XCTAssertEqual(built.composition.duration.seconds, 8, accuracy: 0.05)
        let first = stretches(built.voiceTracks[0]), second = stretches(built.voiceTracks[1])
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(first.map(\.at), [0, 4].map { $0 as Double }, accuracy: 0.05)
        XCTAssertEqual(first.map(\.from), [0, 6].map { $0 as Double }, accuracy: 0.05)
        XCTAssertEqual(second.map(\.at), first.map(\.at), accuracy: 0.001)
        XCTAssertEqual(second.map(\.from), first.map(\.from), accuracy: 0.001)
        XCTAssertEqual(second.map(\.length), first.map(\.length), accuracy: 0.001)
    }

    func testSpeedScalesEveryVoiceWithThePicture() async throws {
        // Spec: editor-voice-tracks R3.2
        let clip = try await makeClip(seconds: 6)
        let a = try await makeVoice(seconds: 6)
        let segment = EditSegment(id: UUID(), url: clip, fileDuration: 6, srcStart: 0, srcEnd: 6)
        let timeline = EditSequence(segments: [segment])
            .timeline(cuts: [], speed: [EditSpeedSpan(start: 2, end: 4, factor: 2)])
        let built = try await EditComposition.build(urls: [clip], pieces: timeline.pieces,
                                                    speed: timeline.speedRanges, voices: [a])
        XCTAssertEqual(built.composition.duration.seconds, 5, accuracy: 0.05)
        let total = stretches(built.voiceTracks[0]).map(\.length).reduce(0, +)
        XCTAssertEqual(total, 5, accuracy: 0.05)
    }

    func testVideoStartingLaterShiftsWhereVoicesAreRead() async throws {
        // Spec: editor-voice-tracks R4.1
        let clip = try await makeLateClip(seconds: 4, by: 0.5)
        let a = try await makeVoice(seconds: 4)
        let asset = AVURLAsset(url: clip)
        let videoTrack = try await asset.loadTracks(withMediaType: .video)[0]
        let videoStart = await EditComposition.firstVideoTime(of: videoTrack)
        XCTAssertGreaterThan(videoStart, 0.1)   // the fixture really starts late
        let duration = try await asset.load(.duration).seconds
        let pieces = [EditSequence.Piece(segmentIndex: 0, timelineStart: 0, timelineEnd: duration,
                                         srcStart: videoStart + 1, srcEnd: videoStart + 3)]
        let built = try await EditComposition.build(urls: [clip], pieces: pieces, voices: [a])
        let read = stretches(built.voiceTracks[0])
        XCTAssertEqual(read.first?.from ?? -1, 1, accuracy: 0.05)   // video time 1 s into the take
        XCTAssertEqual(read.first?.at ?? -1, 0, accuracy: 0.05)
    }

    func testMixHasOneVolumePerVoiceAndNoneWithoutVoices() async throws {
        // Spec: editor-voice-tracks R3.3, R3.4
        let clip = try await makeClip(seconds: 2)
        let a = try await makeVoice(seconds: 2), b = try await makeVoice(seconds: 2)
        let pieces = EditComposition.wholeFilePieces(fileDurations: [2])
        let built = try await EditComposition.build(urls: [clip], pieces: pieces, voices: [a, b])
        let mix = try XCTUnwrap(EditComposition.audioMix(for: built, volumes: [0, 1.5]))
        XCTAssertEqual(mix.inputParameters.count, 2)
        var volumes: [Float] = []
        for parameters in mix.inputParameters {
            var start: Float = -1, end: Float = -1
            var range = CMTimeRange.zero
            XCTAssertTrue(parameters.getVolumeRamp(for: .zero, startVolume: &start, endVolume: &end, timeRange: &range))
            volumes.append(start)
        }
        XCTAssertEqual(volumes, [0, 1.5])
        let plain = try await EditComposition.build(urls: [clip], pieces: pieces)
        XCTAssertNil(EditComposition.audioMix(for: plain, volumes: []))
        XCTAssertTrue(plain.voiceTracks.isEmpty)
    }

    func testAMissingVoiceFileStaysSilentWithoutFailingTheBuild() async throws {
        // Spec: editor-voice-tracks R4.3
        let clip = try await makeClip(seconds: 2)
        let gone = directory.appendingPathComponent("nope.m4a")
        let built = try await EditComposition.build(urls: [clip],
                                                    pieces: EditComposition.wholeFilePieces(fileDurations: [2]),
                                                    voices: [gone])
        XCTAssertEqual(built.voiceTracks.count, 1)
        XCTAssertTrue(stretches(built.voiceTracks[0]).isEmpty)
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double,
                            file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
