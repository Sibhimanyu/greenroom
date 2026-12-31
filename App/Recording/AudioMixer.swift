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
//  held back 150 ms so the slower source can catch up (700 ms while a phone is in it). A source that has gone
//  quiet (a muted microphone, nothing playing) simply counts as silence: the
//  other one carries the clock. The two are added at full level and clipped at
//  full scale; there is no automatic gain.
//
//  Not thread safe: SessionRecorder calls it from its one writer queue. Broken input (a stamp that is not a real
//  time, one that jumps by more than 30 s, a half frame, NaN samples) is refused, restarted from or cleaned, never trapped
//  on (studio-recording R104.1).
//  No app-only dependencies; the tests compile this file as it is.
//

import Accelerate
import AudioToolbox
import CoreMedia
import Foundation

final class AudioMixer {
    /// `guests`: the direct guests of a room (step 20 L), apart from the call's people: two streams in one lane
    /// would be trimmed against each other.
    enum Source: Hashable { case microphone, system, meeting, share, guests, phone(String)
        /// A room presenter\u{2019}s computer sound, from their laptop.
        case presenter }

    /// Whether a take's meeting lane is opened now (`SessionRecorder.openMeetingLane`): only a rolling take that
    /// lacks it.
    static func opensMeetingLane(rolling: Bool, open: Bool) -> Bool { rolling && !open }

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
    /// While a room's phone is in the mix: its sound comes over the network, and what is later than the wait is lost.
    static let phoneLatencyFrames: Int64 = 33_600   // 700 ms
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
    private var guests = Lane()
    private var presenter = Lane()
    /// A room's phones, a lane each.
    private var phones: [String: Lane] = [:]
    /// A room's phone is on and not yet heard: the longer wait starts now, or its first moments are lost.
    var waitsForPhones = false
    /// The limiter's gain. It works only once a phone is in the mix: the same voice on two microphones adds up.
    private var gain: Float = 1
    private var limits = false
    static let ceiling: Float = 0.98
    /// The Mac and a room's phone hearing one voice (`RoomDoubledVoice`).
    private var doubled = RoomDoubledVoice()

    init() {}

    /// Drop everything; the next buffer starts a fresh grid.
    func reset() {
        origin = nil; out = 0; mic = Lane(); system = Lane(); meeting = Lane(); share = Lane(); guests = Lane(); presenter = Lane()
        phones = [:]; gain = 1; limits = false; doubled = RoomDoubledVoice()
    }

    private var latestEnd: Int64 { phones.values.reduce(max(mic.end, system.end, meeting.end, share.end, guests.end, presenter.end)) { max($0, $1.end) } }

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
            mic = Lane(); system = Lane(); meeting = Lane(); share = Lane(); guests = Lane(); presenter = Lane(); phones = [:]
            origin = time; out = 0; base = time; startFrame = 0
            restarts += 1
        }
        if case .phone = source { limits = true }
        let input = samples[..<whole]
        // In place: a copy of the lane held here while it is drained would have the whole of it copied, twice a block.
        switch source {
        case .microphone: Self.put(input, at: startFrame, out: out, into: &mic)
        case .system: Self.put(input, at: startFrame, out: out, into: &system)
        case .meeting: Self.put(input, at: startFrame, out: out, into: &meeting)
        case .share: Self.put(input, at: startFrame, out: out, into: &share)
        case .guests: Self.put(input, at: startFrame, out: out, into: &guests)
        case .presenter: Self.put(input, at: startFrame, out: out, into: &presenter)
        case .phone(let id): Self.put(input, at: startFrame, out: out, into: &phones[id, default: Lane()])
        }
        drain(until: latestEnd - (phones.isEmpty && !waitsForPhones ? Self.latencyFrames : Self.phoneLatencyFrames))
    }

    /// A block on the end of its lane, stamped `startFrame`; `out` is the next frame to be emitted.
    private static func put(_ samples: ArraySlice<Float>, at startFrame: Int64, out: Int64, into lane: inout Lane) {
        var input = samples
        if lane.samples.isEmpty {
            // Nothing pending: begin at the stamp, minus whatever was already emitted.
            let start = max(startFrame, out)
            input = input.dropFirst(Int(start - startFrame) * 2)
            lane.start = start
        } else {
            let gap = startFrame - lane.end
            if gap > toleranceFrames {
                lane.samples.append(contentsOf: repeatElement(0, count: Int(gap) * 2))
            } else if gap < -toleranceFrames {
                input = input.dropFirst(Int(-gap) * 2)       // overlap: keep what we have
            }
        }
        lane.samples.append(contentsOf: input)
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
            if phones.isEmpty { Self.mix(&mic, into: &mixed, at: out) } else { mixMicrophones(into: &mixed) }
            Self.mix(&system, into: &mixed, at: out)
            Self.mix(&meeting, into: &mixed, at: out)
            Self.mix(&share, into: &mixed, at: out)
            Self.mix(&guests, into: &mixed, at: out)
            Self.mix(&presenter, into: &mixed, at: out)
            if limits { limit(&mixed) }
            // Full-scale clip; a sum that is NaN or infinite (a bad sample from a source) is silence, not a poisoned file.
            mixed.withUnsafeMutableBufferPointer { p in
                for i in 0..<p.count { let v = p[i]; p[i] = v.isFinite ? min(max(v, -1), 1) : 0 }
            }
            let chunk = Chunk(start: origin + Double(out) / Self.sampleRate, samples: mixed)
            out += hop
            onChunk?(chunk)
        }
    }

    /// The Mac's microphone and each phone's, each on its own first, so one voice heard twice is turned down once.
    private func mixMicrophones(into mixed: inout [Float]) {
        let ids = phones.keys.sorted()
        var heard = [[Float]](repeating: [Float](repeating: 0, count: Self.hop * 2), count: ids.count + 1)
        Self.mix(&mic, into: &heard[0], at: out)
        for (i, id) in ids.enumerated() { Self.mix(&phones[id, default: Lane()], into: &heard[i + 1], at: out) }
        let gains = doubled.gains(["mic"] + ids, heard)
        for (n, (from, to)) in gains.enumerated() {
            for i in 0..<Self.hop {
                let g = from + (to - from) * Float(i + 1) / Float(Self.hop)
                mixed[i * 2] += heard[n][i * 2] * g
                mixed[i * 2 + 1] += heard[n][i * 2 + 1] * g
            }
        }
    }

    /// Turns a piece that would clip down to fit, at once, and lets the level back up over about a second.
    private func limit(_ mixed: inout [Float]) {
        let peak = mixed.reduce(0) { $1.isFinite ? max($0, abs($1)) : $0 }
        let fits = peak > Self.ceiling ? Self.ceiling / peak : 1
        let next = fits < gain ? fits : min(fits, gain + 0.01)
        let from = fits < gain ? next : gain
        let frames = mixed.count / 2
        for i in 0..<frames {
            let g = from + (next - from) * Float(i + 1) / Float(frames)
            mixed[i * 2] *= g
            mixed[i * 2 + 1] *= g
        }
        gain = next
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

// MARK: - One voice, two microphones

/// A room's Mac and phone in one place both hear whoever speaks, and the two copies, apart by some milliseconds,
/// sound doubled. When two microphones carry the same sound at some short delay, the quieter one is turned down.
/// Different voices do not line up at any delay, so they are left alone. Only the mix: each voice file keeps its own.
struct RoomDoubledVoice {
    /// Compared at 4 kHz: the mean of every 12 samples.
    private static let step = 12
    private static let window = 1_600        // 400 ms
    private static let maxDelay = 800        // 200 ms either way
    static let same: Float = 0.6             // of 1, how alike at the best delay
    static let turnedDown: Float = 0.12
    private static let checkEvery = 10       // pieces (100 ms)
    private static let holdFor = 8           // checks a finding lasts through quiet or doubt

    private var history: [String: [Float]] = [:]
    private var current: [String: Float] = [:]
    private var held: [String: Int] = [:]
    private var pieces = 0

    /// For each microphone, the gain at the start and end of this piece. `heard` is interleaved stereo, `ids` its names.
    mutating func gains(_ ids: [String], _ heard: [[Float]]) -> [(Float, Float)] {
        for (n, id) in ids.enumerated() {
            var past = history[id] ?? [Float](repeating: 0, count: Self.window + Self.maxDelay)
            let piece = heard[n]
            for start in Swift.stride(from: 0, to: piece.count / 2 - Self.step + 1, by: Self.step) {
                var sum: Float = 0
                for i in start..<start + Self.step { sum += piece[i * 2] + piece[i * 2 + 1] }
                past.append(sum / Float(Self.step * 2))
            }
            past.removeFirst(past.count - (Self.window + Self.maxDelay))
            history[id] = past
        }
        pieces += 1
        if pieces % Self.checkEvery == 0 { look(ids) }
        return ids.map { id in
            let from = current[id] ?? 1
            let goal: Float = (held[id] ?? 0) > 0 ? Self.turnedDown : 1
            let to = goal < from ? max(goal, from - 0.1) : min(goal, from + 0.03)
            current[id] = to
            return (from, to)
        }
    }

    private mutating func look(_ ids: [String]) {
        for id in ids { held[id] = max(0, (held[id] ?? 0) - 1) }
        for a in ids.indices {
            for b in ids.indices where b > a {
                guard let x = history[ids[a]], let y = history[ids[b]] else { continue }
                guard let found = Self.alike(x, y), found.alike >= Self.same else { continue }
                // The one already down stays down unless it became clearly the louder, so the two never trade places.
                var quieter = found.first < found.second ? a : b
                if (held[ids[a]] ?? 0) > 0, found.first < found.second * 1.5 { quieter = a }
                if (held[ids[b]] ?? 0) > 0, found.second < found.first * 1.5 { quieter = b }
                held[ids[quieter]] = Self.holdFor
                held[ids[quieter == a ? b : a]] = 0
            }
        }
    }

    /// How alike the newest `window` of the two are at their best delay (0 to 1), and how loud each was there.
    /// Nil while either is silent.
    static func alike(_ x: [Float], _ y: [Float]) -> (alike: Float, first: Float, second: Float)? {
        guard x.count >= window + maxDelay, y.count == x.count else { return nil }
        var best: Float = 0, first: Float = 0, second: Float = 0
        let newest = x.count - window, length = vDSP_Length(window)
        x.withUnsafeBufferPointer { x in
            y.withUnsafeBufferPointer { y in
                // Each in turn is looked for earlier in the other's history, so either may lead. vDSP: a Debug
                // build's own loop over this would hold up the writer queue.
                for (earlier, latest, swapped) in [(x.baseAddress!, y.baseAddress!, false), (y.baseAddress!, x.baseAddress!, true)] {
                    var b: Float = 0
                    vDSP_svesq(latest + newest, 1, &b, length)
                    for delay in 0...maxDelay where b > 1e-3 {
                        var dot: Float = 0, a: Float = 0
                        vDSP_dotpr(earlier + newest - delay, 1, latest + newest, 1, &dot, length)
                        vDSP_svesq(earlier + newest - delay, 1, &a, length)
                        guard a > 1e-3 else { continue }
                        let r = abs(dot) / (a * b).squareRoot()
                        if r > best {
                            best = r
                            (first, second) = swapped ? (b, a) : (a, b)
                        }
                    }
                }
            }
        }
        return best > 0 ? (best, first, second) : nil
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
