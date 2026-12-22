//
//  OpusEncoder.swift
//
//  20 ms blocks of mono 48 kHz floats in, one Opus packet per block out, through the system's own encoder
//  (AVAudioConverter to kAudioFormatOpus, macOS 11+): no library added. It is the exact mirror of
//  `OpusPacketDecoder` in App/WifiCam/WifiMicIngest.swift, which is what the host decodes with
//  (mono, 48 kHz, 960 frames per packet). One packet per WifiCamWire message (kind 4).
//
import AVFoundation
import Foundation

final class OpusEncoder {
    static let rate = Double(PhoneMicRules.rate)
    static let blockFrames = AVAudioFrameCount(OpusBlocker.blockFrames)

    private let converter: AVAudioConverter
    private let pcm: AVAudioFormat
    private let opus: AVAudioFormat

    private let channels: Int

    /// `bitRate` in bits per second; 32 kbps mono is clear speech. With two channels the blocks are interleaved.
    init?(bitRate: Int = 32_000, channels: Int = 1) {
        var asbd = AudioStreamBasicDescription(mSampleRate: Self.rate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
                                               mFramesPerPacket: UInt32(Self.blockFrames), mBytesPerFrame: 0, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 0, mReserved: 0)
        guard let o = AVAudioFormat(streamDescription: &asbd),
              let p = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.rate, channels: AVAudioChannelCount(channels), interleaved: channels > 1),
              let c = AVAudioConverter(from: p, to: o) else { return nil }
        c.bitRate = bitRate
        converter = c; pcm = p; opus = o
        self.channels = channels
    }

    /// One packet for exactly `blockFrames` frames (times the channels); nil when the encoder did not produce one.
    func encode(_ block: [Float]) -> Data? {
        guard block.count == Int(Self.blockFrames) * channels,
              let input = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: Self.blockFrames), let channel = input.floatChannelData else { return nil }
        block.withUnsafeBufferPointer { channel[0].update(from: $0.baseAddress!, count: block.count) }
        input.frameLength = Self.blockFrames
        let out = AVAudioCompressedBuffer(format: opus, packetCapacity: 4, maximumPacketSize: converter.maximumOutputPacketSize)
        var given = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if given { outStatus.pointee = .noDataNow; return nil }
            given = true; outStatus.pointee = .haveData; return input
        }
        guard status != .error, error == nil, out.packetCount > 0, out.byteLength > 0 else { return nil }
        return Data(bytes: out.data, count: Int(out.byteLength))
    }
}
