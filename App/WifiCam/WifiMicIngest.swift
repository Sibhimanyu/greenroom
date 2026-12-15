//
//  WifiMicIngest.swift
//  Greenroom
//
//  The phone's microphone on the Mac (studio-recording R122): decodes each block the phone sends (Opus through
//  AudioToolbox, or 16-bit PCM), keeps its meter reading, lines its clock up with this Mac's (`PhoneAudioAligner`)
//  and hands the 48 kHz mono block, stamped on the host clock, to `onBlock`. It never touches the live program or
//  the recording's mix: what receives `onBlock` (the take's separate voices) is the only place it goes.
//  Called on the server's queue; the meter is read from the main thread, so state sits behind one lock.
//
import AVFoundation
import CoreMedia
import Foundation

final class WifiMicIngest: @unchecked Sendable {
    /// A block ready for the take's own voice file: mono, 48 kHz, first frame at this host-clock second.
    var onBlock: (([Float], Double) -> Void)?
    /// The phone started or stopped sending a microphone (main-thread hop is the receiver's job).
    var onSendingChanged: ((Bool) -> Void)?

    private let lock = NSLock()
    private var config: WifiCamWire.AudioConfig?
    private var opus: OpusPacketDecoder?
    private var aligner = PhoneAudioAligner()
    private var level: (db: Double, at: Double)?
    private var blocks = 0

    static func hostSeconds() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    /// Whether a microphone is arriving: a format was announced and a block came in the last second.
    var isSending: Bool {
        lock.lock(); defer { lock.unlock() }
        guard config != nil, let level else { return false }
        return Self.hostSeconds() - level.at < 1.0
    }

    /// The meter's reading in dBFS; nil when nothing came lately (the page is in the background, or no microphone).
    func levelDB() -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let level, Self.hostSeconds() - level.at < PhoneMicRules.levelFreshSeconds else { return nil }
        return level.db
    }

    /// The format the phone will send in (nil: it sends none; refused permission, an old browser).
    func configure(_ cfg: WifiCamWire.AudioConfig?) {
        lock.lock()
        config = cfg
        aligner.reset()
        level = nil
        blocks = 0
        opus = (cfg?.kind == .opus) ? OpusPacketDecoder(channels: max(1, cfg?.channels ?? 1)) : nil
        lock.unlock()
        onSendingChanged?(false)
    }

    /// The live device ended or changed: start over.
    func reset() { configure(nil) }

    func submit(_ header: WifiCamWire.FrameHeader, _ payload: Data) {
        let arrival = Self.hostSeconds()
        lock.lock()
        guard let cfg = config, cfg.kind == header.kind else { lock.unlock(); return }
        var samples: [Float]
        switch header.kind {
        case .opus: samples = opus?.decode(payload) ?? []
        case .pcm16:
            samples = PhoneMicRules.floats(pcm16: payload)
            if cfg.rate != PhoneMicRules.rate, !samples.isEmpty {
                samples = PhoneMicRules.stretched(samples, to: samples.count * PhoneMicRules.rate / cfg.rate)
            }
        default: samples = []
        }
        guard !samples.isEmpty else { lock.unlock(); return }
        level = (PhoneMicRules.levelDB(samples), arrival)
        let first = blocks == 0
        blocks += 1
        let placement = aligner.place(stampSeconds: Double(header.timestampMicros) / 1_000_000, frames: samples.count, arrival: arrival)
        lock.unlock()
        if first { onSendingChanged?(true) }
        let out = placement.outFrames == samples.count ? samples : PhoneMicRules.stretched(samples, to: placement.outFrames)
        onBlock?(out, placement.hostStart)
    }
}

/// One Opus packet in, mono 48 kHz floats out, through the system's decoder.
final class OpusPacketDecoder {
    private let converter: AVAudioConverter?
    private let inFormat: AVAudioFormat?
    private let outFormat: AVAudioFormat?

    init?(channels: Int) {
        var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
                                               mBytesPerPacket: 0, mFramesPerPacket: 960, mBytesPerFrame: 0,
                                               mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 0, mReserved: 0)
        guard let i = AVAudioFormat(streamDescription: &asbd),
              let o = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: AVAudioChannelCount(channels), interleaved: false),
              let c = AVAudioConverter(from: i, to: o) else { return nil }
        inFormat = i; outFormat = o; converter = c
    }

    /// Mono floats (a stereo packet is averaged to mono); empty when the packet would not decode.
    func decode(_ packet: Data) -> [Float] {
        guard let converter, let inFormat, let outFormat, !packet.isEmpty else { return [] }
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
        guard status != .error, error == nil, pcm.frameLength > 0, let channels = pcm.floatChannelData else { return [] }
        let n = Int(pcm.frameLength), count = Int(outFormat.channelCount)
        if count == 1 { return Array(UnsafeBufferPointer(start: channels[0], count: n)) }
        var mono = [Float](repeating: 0, count: n)
        for c in 0..<count { for i in 0..<n { mono[i] += channels[c][i] / Float(count) } }
        return mono
    }
}
