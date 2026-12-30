//
//  AudioMixer.swift
//  Greenroom
//
//  Mixes the microphone, the Mac's own sound and the meeting's audio (Zoom's
//  raw mix of everyone else, docs/specs/meeting-audio.md) into the ONE audio stream the
//  recording has. (Written for Greenroom. Recorditor keeps two audio tracks;
//  Greenroom's players and the ported editor expect a single AAC track.)
//
//  How it lines the two up: both sources are stamped on the host clock, the
//  same clock as the stage frames. Each buffer is placed on a 48 kHz grid by
//  its own timestamp, not by when it happened to arrive. Small jitter between a
//  buffer's stamp and where the last one ended (under 10 ms) is ignored, so a
//  steady source is copied through untouched; a bigger gap is filled with
//  silence and a bigger overlap is trimmed, so the two never drift apart by
//  more than that.
//
//  Output is cut into fixed 10 ms chunks, each stamped on the same grid, and
//  held back 150 ms so the slower source can catch up. A source that has gone
//  quiet (a muted microphone, nothing playing) simply counts as silence: the
//  other one carries the clock. The two are added at full level and clipped at
//  full scale; there is no automatic gain.
//
//  Not thread safe: SessionRecorder calls it from its one writer queue. Broken input (a stamp that is not a real
//  time, one that jumps by more than 30 s, a half frame, NaN samples) is refused, restarted from or cleaned, never trapped
//  on (studio-recording R104.1).
//  No app-only dependencies; the tests compile this file as it is.
//

import AudioToolbox
import CoreMedia
import Foundation

final class AudioMixer {
    enum Source { case microphone, system, meeting, share }

    /// One run of mixed audio: interleaved stereo Float32 at 48 kHz.
    struct Chunk: Equatable {
        /// Host-clock seconds of its first frame.
        var start: Double
        var samples: [Float]
        var frames: Int { samples.count / 2 }
    }

    static let sampleRate = 48_000.0
    /// 10 ms.
    static let hop = 480
    /// How long output is held back so the slower source can arrive.
    static let latencyFrames: Int64 = 7_200   // 150 ms
    /// Stamp jitter this small is not a gap or an overlap.
    static let toleranceFrames: Int64 = 480

    /// A buffer stamped further than this from where the output is (a clock that jumped, a broken stamp) is not a gap to
    /// fill or an overlap to trim: the grid starts over from it (studio-recording R104.1). 30 s.
    static let maxJumpFrames: Int64 = 30 * 48_000

    var onChunk: ((Chunk) -> Void)?

    /// Counts, for the log and the tests: blocks refused for a broken stamp, and times the grid started over.
    private(set) var rejectedBlocks = 0
    private(set) var restarts = 0

    private struct Lane {
        var samples: [Float] = []           // interleaved stereo
        var start: Int64 = 0                // grid frame of samples[0]
        var frames: Int64 { Int64(samples.count / 2) }
        var end: Int64 { start + frames }
    }

    private var origin: Double?             // host seconds of grid frame 0
    private var out: Int64 = 0              // next grid frame to emit
    private var mic = Lane()
    private var system = Lane()
    private var meeting = Lane()
    /// Computer sound a participant shares with their screen (meeting-audio R10.4).
    private var share = Lane()

    init() {}

    /// Drop everything; the next buffer starts a fresh grid.
    func reset() {
        origin = nil; out = 0; mic = Lane(); system = Lane(); meeting = Lane(); share = Lane()
    }

    private subscript(source: Source) -> Lane {
        get {
            switch source { case .microphone: return mic; case .system: return system; case .meeting: return meeting; case .share: return share }
        }
        set {
            switch source { case .microphone: mic = newValue; case .system: system = newValue; case .meeting: meeting = newValue; case .share: share = newValue }
        }
    }

    private var latestEnd: Int64 { max(mic.end, system.end, meeting.end, share.end) }

    /// Adds interleaved stereo samples whose first frame is stamped `time` (host seconds).
    /// A stamp that is not a real time is refused; one far from the output restarts the grid (R104.1). An odd trailing
    /// sample (half a frame) is cut, so the lane never goes out of step with its channels.
    func add(_ samples: [Float], at time: Double, from source: Source) {
        guard SoundGuards.isSaneTime(time) else { rejectedBlocks += 1; return }
        let whole = samples.count & ~1
        guard whole > 0 else { return }
        if origin == nil { origin = time; out = 0 }
        guard var base = origin else { return }
        var startFrame = Self.frame(of: time, origin: base)
        if startFrame - out > Self.maxJumpFrames || startFrame < out - Self.maxJumpFrames {
            // Hand over what is held on the old grid, then start again from this stamp.
            flush()
            mic = Lane(); system = Lane(); meeting = Lane(); share = Lane()
            origin = time; out = 0; base = time; startFrame = 0
            restarts += 1
        }
        var lane = self[source]
        var input = samples[..<whole]
        var start = startFrame

        if lane.samples.isEmpty {
            // Nothing pending: begin at the stamp, minus whatever was already emitted.
            start = max(startFrame, out)
            input = input.dropFirst(Int(start - startFrame) * 2)
            lane.start = start
        } else {
            let gap = startFrame - lane.end
            if gap > Self.toleranceFrames {
                lane.samples.append(contentsOf: repeatElement(0, count: Int(gap) * 2))
            } else if gap < -Self.toleranceFrames {
                input = input.dropFirst(Int(-gap) * 2)       // overlap: keep what we have
            }
        }
        lane.samples.append(contentsOf: input)
        self[source] = lane
        drain(until: latestEnd - Self.latencyFrames)
    }

    private static func frame(of time: Double, origin: Double) -> Int64 {
        Int64(SoundGuards.clampedInt(((time - origin) * sampleRate).rounded()))
    }

    /// Emits everything still held (the last chunk padded with silence).
    func flush() {
        let end = latestEnd
        guard origin != nil, end > out else { return }
        let hops = (end - out + Int64(Self.hop) - 1) / Int64(Self.hop)
        drain(until: out + hops * Int64(Self.hop))
    }

    private func drain(until horizon: Int64) {
        guard let origin else { return }
        let hop = Int64(Self.hop)
        while out + hop <= horizon {
            var mixed = [Float](repeating: 0, count: Self.hop * 2)
            Self.mix(&mic, into: &mixed, at: out)
            Self.mix(&system, into: &mixed, at: out)
            Self.mix(&meeting, into: &mixed, at: out)
            Self.mix(&share, into: &mixed, at: out)
            // Full-scale clip; a sum that is NaN or infinite (a bad sample from a source) is silence, not a poisoned file.
            mixed.withUnsafeMutableBufferPointer { p in
                for i in 0..<p.count { let v = p[i]; p[i] = v.isFinite ? min(max(v, -1), 1) : 0 }
            }
            let chunk = Chunk(start: origin + Double(out) / Self.sampleRate, samples: mixed)
            out += hop
            onChunk?(chunk)
        }
    }

    /// Adds the lane's frames for [at, at + hop) into `mixed` and drops them from the lane.
    private static func mix(_ lane: inout Lane, into mixed: inout [Float], at: Int64) {
        let hop = Int64(Self.hop)
        defer {
            // Everything before the end of this chunk is spent.
            let spent = min(max(at + hop - lane.start, 0), lane.frames)
            if spent > 0 { lane.samples.removeFirst(Int(spent) * 2); lane.start += spent }
            if lane.samples.isEmpty { lane.start = at + hop }
        }
        guard lane.frames > 0, lane.start < at + hop else { return }
        let lead = max(lane.start - at, 0)                   // silence before it begins
        let count = min(lane.frames, hop - lead)
        guard count > 0 else { return }
        // Unsafe pointers: this runs 100 times a second per lane, and a Debug build's bounds checks made it the
        // slowest thing on the writer queue. `count` and `lead` are within the hop and the lane by the guards above.
        let n = Int(count) * 2, offset = Int(lead) * 2
        // Never a trap on the sound path (R104): out of range is skipped, a moment of silence at worst.
        guard offset + n <= mixed.count, n <= lane.samples.count else { return }
        lane.samples.withUnsafeBufferPointer { src in
            mixed.withUnsafeMutableBufferPointer { dst in
                for i in 0..<n { dst[offset + i] += src[i] }
            }
        }
    }
}

// MARK: - Sample buffer conversion

extension AudioMixer {
    /// Interleaved stereo Float32 from a CoreAudio sample buffer (the microphone's
    /// interleaved buffers and ScreenCaptureKit's planar ones both come out the
    /// same), and its first frame's host-clock seconds. Nil when the buffer is not
    /// 48 kHz Float32 PCM (nothing else is mixed, rather than mixed wrongly).
    static func floats(from buffer: CMSampleBuffer) -> (samples: [Float], time: Double)? {
        guard CMSampleBufferIsValid(buffer),
              let format = CMSampleBufferGetFormatDescription(buffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              asbd.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              asbd.mBitsPerChannel == 32,
              asbd.mSampleRate == sampleRate,
              asbd.mChannelsPerFrame >= 1, asbd.mChannelsPerFrame <= 64 else { return nil }
        let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        guard SoundGuards.isSaneTime(time) else { return nil }
        let frames = CMSampleBufferGetNumSamples(buffer)
        // 10 minutes in one buffer is not sound from a capture; refuse it rather than allocate for it.
        guard frames > 0, frames <= 28_800_000 else { return nil }

        var needed = 0
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            buffer, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil) == noErr,
              needed > 0, needed <= 4096 else { return nil }
        // Never less than one whole AudioBufferList, whatever size the buffer reported.
        let size = max(needed, MemoryLayout<AudioBufferList>.size)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            buffer, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: size,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block) == noErr
        else { return nil }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard buffers.count >= 1 else { return nil }
        let channels = Int(asbd.mChannelsPerFrame)
        let planar = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0

        var out = [Float](repeating: 0, count: frames * 2)
        if planar {
            guard let left = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return nil }
            let rightBuffer = buffers.count > 1 ? buffers[1] : buffers[0]
            guard let right = rightBuffer.mData?.assumingMemoryBound(to: Float.self) else { return nil }
            // Each plane has its own length: read no further than the shorter one.
            let available = min(Int(buffers[0].mDataByteSize), Int(rightBuffer.mDataByteSize)) / 4
            for i in 0..<min(frames, available) { out[i * 2] = left[i]; out[i * 2 + 1] = right[i] }
        } else {
            guard let data = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return nil }
            let available = Int(buffers[0].mDataByteSize) / 4 / channels
            for i in 0..<min(frames, available) {
                out[i * 2] = data[i * channels]
                out[i * 2 + 1] = data[i * channels + (channels > 1 ? 1 : 0)]
            }
        }
        return (out, time)
    }

    /// A sample buffer for a mixed chunk (interleaved stereo Float32, 48 kHz)
    /// stamped `time`. The caller has already moved `time` for any pause.
    static func sampleBuffer(samples: [Float], at time: CMTime) -> CMSampleBuffer? {
        let frames = samples.count / 2
        guard frames > 0 else { return nil }
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        let bytes = frames * 8
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes,
                                                 blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: bytes, flags: 0, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = samples.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: bytes)
        }
        guard copied == noErr else { return nil }
        var out: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &out)
        return status == noErr ? out : nil
    }
}
