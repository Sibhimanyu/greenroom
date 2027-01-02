//
//  LabSound.swift
//
//  What a tester's Mac plays (the agent's `sound` stream, PROTOCOL.md 8): stereo, so it cannot go through the mono
//  `WifiMicIngest` / `TakeVoices` pair that carry the microphones (both Greenroom's, neither edited). The same
//  rules apply here: `PhoneAudioAligner` lines the blocks up as it does the microphone's, and the take's file is
//  placed on the 48 kHz grid by `VoiceTrack`, so "<Device> sound" lines up with the voices and the pictures, is
//  padded with silence where nothing arrived, and drops what was played during a pause.
//
import AVFoundation
import CoreMedia
import Foundation

/// Interleaved stereo, 48 kHz, first frame at `hostStart` (host-clock seconds).
struct LabSoundBlock {
    var samples: [Float]
    var hostStart: Double
}

enum LabSoundRules {
    /// Both sides averaged: what the monitor plays and the player's lane reads.
    static func mono(_ stereo: [Float]) -> [Float] {
        (0..<(stereo.count / 2)).map { (stereo[$0 * 2] + stereo[$0 * 2 + 1]) * 0.5 }
    }

    /// `PhoneMicRules.stretched`, each side on its own.
    static func stretched(_ stereo: [Float], toFrames frames: Int) -> [Float] {
        let now = stereo.count / 2
        guard frames != now else { return stereo }
        let left = PhoneMicRules.stretched((0..<now).map { stereo[$0 * 2] }, to: frames)
        let right = PhoneMicRules.stretched((0..<now).map { stereo[$0 * 2 + 1] }, to: frames)
        return (0..<min(left.count, right.count)).flatMap { [left[$0], right[$0]] }
    }

    /// The stretches (ms) where the Mac was playing something: 100 ms windows above silence, gaps under half a second joined.
    static func audibleSpans(mono samples: [Float], rate: Int = 48_000) -> [(start: Int, end: Int)] {
        let window = rate / 10
        var spans: [(start: Int, end: Int)] = []
        var i = 0
        while i < samples.count {
            let end = min(samples.count, i + window)
            if samples[i..<end].contains(where: { abs($0) >= VoiceRules.silencePeak }) {
                let from = i * 1000 / rate, to = end * 1000 / rate
                if let last = spans.last, from - last.end < 500 { spans[spans.count - 1].end = to }
                else { spans.append((from, to)) }
            }
            i = end
        }
        return spans
    }
}

/// One stereo Opus packet in, interleaved floats out (`OpusPacketDecoder` averages to mono).
final class LabStereoOpusDecoder {
    private let converter: AVAudioConverter
    private let inFormat: AVAudioFormat
    private let outFormat: AVAudioFormat

    init?() {
        var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
                                               mFramesPerPacket: 960, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        guard let i = AVAudioFormat(streamDescription: &asbd),
              let o = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let c = AVAudioConverter(from: i, to: o) else { return nil }
        inFormat = i; outFormat = o; converter = c
    }

    func decode(_ packet: Data) -> [Float] {
        guard !packet.isEmpty else { return [] }
        let compressed = AVAudioCompressedBuffer(format: inFormat, packetCapacity: 1, maximumPacketSize: packet.count)
        packet.withUnsafeBytes { raw in
            if let base = raw.baseAddress { memcpy(compressed.data, base, packet.count) }
        }
        compressed.byteLength = UInt32(packet.count)
        compressed.packetCount = 1
        compressed.packetDescriptions?[0] = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        guard let pcm = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: 5760) else { return [] }
        var given = false
        var error: NSError?
        let status = converter.convert(to: pcm, error: &error) { _, outStatus in
            if given { outStatus.pointee = .noDataNow; return nil }
            given = true; outStatus.pointee = .haveData; return compressed
        }
        guard status != .error, error == nil, pcm.frameLength > 0, let ch = pcm.floatChannelData else { return [] }
        var out = [Float](repeating: 0, count: Int(pcm.frameLength) * 2)
        for i in 0..<Int(pcm.frameLength) { out[i * 2] = ch[0][i]; out[i * 2 + 1] = ch[1][i] }
        return out
    }
}

/// The receiving half: `WifiMicIngest` for two channels. Called on the connection's queue.
final class LabSoundIngest: @unchecked Sendable {
    var onBlock: ((LabSoundBlock) -> Void)?

    private let lock = NSLock()
    private var decoder: LabStereoOpusDecoder?
    private var aligner = PhoneAudioAligner()

    /// The format the device announced (nil: it sends none).
    func configure(_ cfg: WifiCamWire.AudioConfig?) {
        lock.lock(); defer { lock.unlock() }
        aligner.reset()
        decoder = cfg?.kind == .opus && cfg?.channels == 2 ? LabStereoOpusDecoder() : nil
    }

    func reset() { configure(nil) }

    func submit(_ header: WifiCamWire.FrameHeader, _ payload: Data) {
        let arrival = WifiMicIngest.hostSeconds()
        lock.lock()
        guard header.kind == .opus, let samples = decoder?.decode(payload), !samples.isEmpty else { lock.unlock(); return }
        let placement = aligner.place(stampSeconds: Double(header.timestampMicros) / 1_000_000, frames: samples.count / 2, arrival: arrival)
        lock.unlock()
        onBlock?(LabSoundBlock(samples: LabSoundRules.stretched(samples, toFrames: placement.outFrames), hostStart: placement.hostStart))
    }
}

/// One tester's "<Device> sound.m4a": stereo AAC, written and padded as `TakeVoices` writes a voice. Every call but
/// `finish` is on the recorder's writer queue; `finish` runs after the take has left it.
final class LabSoundWriter {
    private let url: URL
    private let name: String
    private let log: (String) -> Void
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var track = VoiceTrack()
    private var activity = VoiceActivity()
    private var position = 0.0
    private var failed = false
    private static let silenceBlock = VoiceRules.sampleRate / 10

    init(folder: URL, name: String, log: @escaping (String) -> Void) {
        self.name = name
        self.url = folder.appendingPathComponent(LabTakeFiles.voiceFile(named: name))
        self.log = log
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
            RecordingSafety.apply(to: writer, fragmentSeconds: VoiceRules.fragmentSeconds)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: VoiceRules.sampleRate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw RecorderError.writerRejected("sound input") }
            writer.add(input)
            guard writer.startWriting() else { throw writer.error ?? RecorderError.writerRejected("sound file") }
            writer.startSession(atSourceTime: .zero)
            self.writer = writer; self.input = input
        } catch {
            failed = true
            log("\(name) would not start recording (\(error.localizedDescription)).")
        }
    }

    /// `stereo` starts `seconds` into the take.
    func write(_ stereo: [Float], at seconds: Double) {
        guard !failed, SoundGuards.voiceBlockIsPlaceable(seconds: seconds, position: position) else { return }
        let frames = stereo.count / 2
        let place = track.place(fileSeconds: seconds, frames: frames)
        var cursor = track.written - place.silence - place.keep
        var ok = append(silence: place.silence, cursor: &cursor)
        if ok, place.keep > 0 {
            let kept = Array(stereo[(place.skip * 2)...])
            if append(kept, cursor: &cursor) {
                activity.observe(kept, atFrame: cursor - kept.count / 2)
            } else { ok = false }
        }
        if !ok { track.confirm(written: cursor) }
        check()
    }

    func tick(position now: Double) {
        if now.isFinite { position = max(position, now) }
        guard !failed, now - 1 > 0 else { return }
        var probe = track
        var cursor = track.written
        let missing = probe.pad(toSeconds: now - 1)
        guard missing > 0 else { return }
        if append(silence: missing, cursor: &cursor) { track = probe } else { track.confirm(written: cursor) }
        check()
    }

    /// Pads to the take's length and closes. nil: there is no file.
    func finish(totalSeconds seconds: Double) async -> VoiceEntry? {
        guard let writer, let input, !failed else { try? FileManager.default.removeItem(at: url); return nil }
        var probe = track
        var cursor = track.written
        var left = probe.pad(toSeconds: seconds)
        let deadline = Date().addingTimeInterval(10)
        while left > 0, writer.status == .writing, Date() < deadline {
            if input.isReadyForMoreMediaData {
                let n = min(left, Self.silenceBlock)
                guard append([Float](repeating: 0, count: n * 2), cursor: &cursor) else { break }
                left -= n
            } else {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
        }
        var closed = false
        if writer.status == .writing {
            // A writer in the wrong state raises an Objective-C exception, and a close may never answer.
            let answered = await StageEncoder.within(8) {
                await withCheckedContinuation { c in
                    DispatchQueue(label: "lab.sound.finish").async {
                        if GRCatch({ input.markAsFinished(); writer.finishWriting { c.resume() } }) != nil { c.resume() }
                    }
                }
            }
            closed = answered && writer.status == .completed
        }
        if !closed {
            // What was written in fragments is still on disk, and is kept when it plays. The writer is left alone.
            let why = writer.error?.localizedDescription ?? "writer failed"
            let readable = (try? await AVURLAsset(url: url).load(.duration)).flatMap { $0.isNumeric && $0.seconds > 0 ? $0.seconds : nil }
            guard readable != nil else {
                log("\(name) could not be read back (\(why)); it is left out.")
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            log("\(name) did not close cleanly (\(why)); what plays is kept.")
        }
        // Kept even when the Mac was silent throughout: a silent track says so.
        return VoiceEntry(name: name, userID: 0, file: url.lastPathComponent, firstHeardMs: activity.firstHeardMs,
                          secondsHeard: activity.secondsHeard / 2, beside: true)
    }

    private func append(silence frames: Int, cursor: inout Int) -> Bool {
        var left = frames
        while left > 0 {
            let n = min(left, Self.silenceBlock)
            guard append([Float](repeating: 0, count: n * 2), cursor: &cursor) else { return false }
            left -= n
        }
        return true
    }

    private func append(_ stereo: [Float], cursor: inout Int) -> Bool {
        guard !stereo.isEmpty else { return true }
        guard let input, input.isReadyForMoreMediaData, let buffer = Self.buffer(stereo, atFrame: cursor) else { return false }
        var appended = false
        guard GRCatch({ appended = input.append(buffer) }) == nil, appended else { return false }
        cursor += stereo.count / 2
        return true
    }

    private func check() {
        guard let writer, writer.status == .failed, !failed else { return }
        failed = true
        log("\(name) stopped recording (\(writer.error?.localizedDescription ?? "writer failed")).")
    }

    /// An interleaved stereo Float32 48 kHz sample buffer whose first frame is `frame` on the file's grid.
    private static func buffer(_ stereo: [Float], atFrame frame: Int) -> CMSampleBuffer? {
        let frames = stereo.count / 2
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(VoiceRules.sampleRate), mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
                                               mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                             magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr, let format else { return nil }
        let bytes = frames * 8
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block else { return nil }
        let copied = stereo.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
        guard copied == noErr else { return nil }
        var out: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: CMTime(value: Int64(frame), timescale: Int32(VoiceRules.sampleRate)), packetDescriptions: nil, sampleBufferOut: &out)
        return status == noErr ? out : nil
    }
}
