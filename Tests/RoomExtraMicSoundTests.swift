//
//  RoomExtraMicSoundTests.swift
//  A room's extra microphone is in the recording's mix and in its own file: the edit plays it once, proved with tones.
//

import AVFoundation
import XCTest

@MainActor
final class RoomExtraMicSoundTests: XCTestCase {
    private var directory: URL!
    private let you = 440.0, extra = 1_000.0, guest = 1_700.0

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("RoomExtraMic-\(UUID().uuidString)")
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

    /// A mono 48 kHz AAC file of `seconds`, one tone of 0.2 for each of `hz`.
    private func makeSound(_ url: URL, hz: [Double], seconds: Double = 3) async throws {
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
            let samples = (0..<n).map { i in hz.reduce(into: Float(0)) { sum, f in
                sum += Float(sin(2 * Double.pi * f * Double(written + i) / 48_000)) * 0.2 } }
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
    }

    /// The take as a room leaves it: the mix in the MP4, and `voices` beside it.
    private func makeTake(mix: [Double], voices: [(VoiceEntry, Double)]) async throws -> URL {
        let picture = try await makeClip(seconds: 3)
        let sound = directory.appendingPathComponent("mix.m4a")
        try await makeSound(sound, hz: mix)
        let composition = AVMutableComposition()
        for (url, type) in [(picture, AVMediaType.video), (sound, .audio)] {
            let asset = AVURLAsset(url: url)
            let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid))
            let source = try await asset.loadTracks(withMediaType: type)[0]
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 3, preferredTimescale: 600)), of: source, at: .zero)
        }
        let take = directory.appendingPathComponent("Take.mp4")
        let session = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await session.export(to: take, as: .mp4)
        let folder = VoiceStore.folder(for: take)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (entry, hz) in voices { try await makeSound(folder.appendingPathComponent(entry.file), hz: [hz]) }
        VoiceStore.save(voices.map(\.0), in: folder)
        return take
    }

    private func entry(_ name: String, beside: Bool = false, inMix: Bool = false) -> VoiceEntry {
        VoiceEntry(name: name, userID: 0, file: name + ".m4a", firstHeardMs: 0, secondsHeard: 3,
                   beside: beside ? true : nil, inMix: inMix ? true : nil)
    }

    /// The loudness of each tone in what an export of the edit would hear.
    private func heard(_ take: URL, saved: VoiceMixSettings? = nil) async throws -> (you: Float, extra: Float, guest: Float) {
        let voices = EditorVoices()
        await voices.open(take: take, saved: saved)
        let segment = EditSegment(id: UUID(), url: take, fileDuration: 3, srcStart: 0, srcEnd: 3)
        let built = try await EditComposition.build(urls: [take], pieces: EditSequence(segments: [segment]).timeline(cuts: []).pieces,
                                                    voices: voices.activeURLs, voicesBesideRecordingSound: voices.besideRecordingSound)
        let reader = try AVAssetReader(asset: built.composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: built.composition.tracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1])
        output.audioMix = EditComposition.audioMix(for: built, volumes: voices.activeVolumes,
                                                   recordingVolume: voices.activeRecordingVolume)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples: [Float] = []
        while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            var floats = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = floats.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            samples += floats
        }
        let middle = Array(samples.dropFirst(24_000).prefix(96_000))
        XCTAssertEqual(middle.count, 96_000)
        func level(_ hz: Double) -> Float {
            var s = 0.0, c = 0.0
            for (i, v) in middle.enumerated() {
                let phase = 2 * Double.pi * hz * Double(i) / 48_000
                s += Double(v) * sin(phase); c += Double(v) * cos(phase)
            }
            return Float(2 * (s * s + c * c).squareRoot() / Double(middle.count))
        }
        return (level(you), level(extra), level(guest))
    }

    func testOnYourOwnTheExtraMicrophoneIsHeardOnceEvenWhenTurnedOn() async throws {
        let take = try await makeTake(mix: [you, extra], voices: [(entry("USB mic", beside: true, inMix: true), extra)])
        let plain = try await heard(take)
        XCTAssertEqual(plain.extra, 0.2, accuracy: 0.04)
        var on = VoiceMixSettings()
        on.setMute(false, for: "USB mic.m4a")
        on.setVolume(2, for: "USB mic.m4a")
        let again = try await heard(take, saved: on)
        XCTAssertEqual(again.extra, 0.2, accuracy: 0.04)
        XCTAssertEqual(again.you, 0.2, accuracy: 0.04)
    }

    func testWithAGuestTheVoicesReplaceTheMixAndTheExtraMicrophoneIsStillThereOnce() async throws {
        let take = try await makeTake(mix: [you, extra, guest], voices: [
            (entry("Sam (you)"), you), (entry("Maya"), guest), (entry("USB mic", beside: true, inMix: true), extra)])
        let levels = try await heard(take)
        XCTAssertEqual(levels.you, 0.2, accuracy: 0.04)
        XCTAssertEqual(levels.guest, 0.2, accuracy: 0.04)
        XCTAssertEqual(levels.extra, 0.2, accuracy: 0.04)
    }

    func testARoomTakeSaysWhichFilesAreInTheMix() async throws {
        for (inRoom, expected) in [(true, true), (false, nil)] as [(Bool, Bool?)] {
            let folder = directory.appendingPathComponent("\(inRoom)")
            let queue = DispatchQueue(label: "voices")
            let voices = TakeVoices(folder: folder, ownerName: "Sam", ownerUserID: 0, queue: queue,
                                    lookup: { _, done in done(nil) }, log: { _ in })
            queue.sync {
                voices.besideMicsAreInMix = inRoom
                voices.setFirstFrame(0)
                voices.add(.extraMic(uid: "u", name: "USB mic"), stereo: [Float](repeating: 0.3, count: 96_000), at: 0)
            }
            _ = await voices.finish(totalSeconds: 1)
            let listed = VoiceStore.decode(try Data(contentsOf: VoiceStore.listURL(in: folder)))
            XCTAssertEqual(listed?.first?.inMix, expected)
        }
    }

    func testAMissingFileThatIsAlreadyInTheMixDoesNotStopARender() {
        let listed = [entry("USB mic", beside: true, inMix: true)]
        XCTAssertEqual(ExportRules.missingVoices(listed: listed, saved: nil) { _ in false }, [])
    }
}
