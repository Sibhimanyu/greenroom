//
//  PhoneMicRules.swift
//  Greenroom
//
//  The Wi-Fi phone's own microphone (docs/specs/studio-recording.md R122): the pure decisions. What the voice file is
//  called, whether a take records it, how the phone's audio clock is lined up with this Mac's (the drift math), how a
//  16-bit block becomes floats, and the meter's reading. Foundation only; the tests compile this file as it is.
//
//  Alignment in one paragraph. The phone stamps each block with its own clock (microseconds). Only the SPACING of those
//  stamps is trusted, not their base: this Mac turns them into its own clock with one offset, the lowest
//  (arrival - stamp) seen, which is the arrival with the least network delay (a leaky minimum: it may creep up by
//  `offsetLeakPerSecond` so a slower phone clock is followed). The block then belongs at stamp + offset. Blocks are
//  written back to back, counted in samples, so network jitter never shows. The count is compared with where the
//  stamps say the block belongs: a small error is squeezed or stretched out of the next block (linear resampling, at
//  most `maxStretch`), which is how the phone's audio clock running a little fast or slow is followed; an error over
//  `reanchorSeconds` (a stall, a reconnect) is a real gap or overlap and the file is placed at the stamp instead.
//
import Foundation

enum PhoneMicRules {
    /// Our voice files, and the editor's lists, are 48 kHz mono.
    static let rate = 48_000

    /// R122.3: "Sibhi's iPhone (Wi-Fi)" is recorded as "Sibhi's iPhone mic".
    static func voiceName(cardName: String) -> String {
        var name = cardName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasSuffix("(Wi-Fi)") { name = String(name.dropLast("(Wi-Fi)".count)).trimmingCharacters(in: .whitespaces) }
        return (name.isEmpty ? "Phone" : name) + " mic"
    }

    /// The console's sound row for the phone: its voice name, and the small note under it.
    static let note = "Recorded on its own track"

    /// R122.4: a take records the phone's microphone whenever a phone is paired (so one that connects mid-take is
    /// in it), whether or not its picture is on or in the shot. Nothing is written until sound arrives.
    static func takeWantsPhoneMic(pairedPhones: Int) -> Bool { pairedPhones > 0 }

    /// The sound row shows while the phone is connected and sending a microphone.
    static func showsRow(connected: Bool, sendingAudio: Bool) -> Bool { connected && sendingAudio }

    /// How long a block with no news makes the meter rest (the phone's page went to the background).
    static let levelFreshSeconds: Double = 0.6

    // MARK: Samples

    /// 16-bit little-endian mono PCM to floats in -1...1.
    static func floats(pcm16 data: Data) -> [Float] {
        let n = data.count / 2
        var out = [Float](repeating: 0, count: n)
        data.withUnsafeBytes { raw in
            for i in 0..<n {
                let v = Int16(bitPattern: UInt16(raw[2 * i]) | UInt16(raw[2 * i + 1]) << 8)
                out[i] = Float(v) / 32768
            }
        }
        return out
    }

    /// Peak in dBFS (the recorder's `SoundCheckRules.decibels` rule: -infinity for silence), for the meter.
    static func levelDB(_ samples: [Float]) -> Double {
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        return peak <= 0 ? -.infinity : Double(20 * log10(Double(peak)))
    }

    /// Linear resampling of `samples` to exactly `count` frames (count within 1% of the length: a nudge, not a conversion).
    static func stretched(_ samples: [Float], to count: Int) -> [Float] {
        guard count > 0, samples.count > 1, count != samples.count else { return count <= 0 ? [] : samples }
        var out = [Float](repeating: 0, count: count)
        let ratio = Double(samples.count - 1) / Double(max(1, count - 1))
        for i in 0..<count {
            let pos = Double(i) * ratio
            let lo = Int(pos), hi = min(samples.count - 1, lo + 1)
            let f = Float(pos - Double(lo))
            out[i] = samples[lo] * (1 - f) + samples[hi] * f
        }
        return out
    }
}

/// Lines the phone's audio clock up with this Mac's, block by block (see the file's note).
struct PhoneAudioAligner: Equatable {
    /// An error under this is left alone (a block is 20 ms).
    static let toleranceSeconds = 0.010
    /// An error over this is a real gap or overlap: the next block is placed at its stamp.
    static let reanchorSeconds = 0.25
    /// Largest squeeze or stretch of one block (0.5%: inaudible on a voice).
    static let maxStretch = 0.005
    /// Share of the error taken out in one block.
    static let gain = 0.25
    /// How fast the least-delay offset may creep up, seconds per second (200 ppm: wider than any real clock error).
    static let offsetLeakPerSecond = 200e-6

    struct Placement: Equatable {
        /// Host-clock seconds of the block's first frame, where the sample count says it is (the file stays continuous).
        var hostStart: Double
        /// How many frames the block should be after the nudge (equal to its length when there is nothing to fix).
        var outFrames: Int
        /// True when the block was placed at its stamp because the clocks had parted (a gap or overlap on purpose).
        var reanchored: Bool
    }

    private var offset: Double?
    private var lastStamp: Double = 0
    private var anchor: Double = 0
    private(set) var written = 0
    private var started = false

    /// The most recent estimate of (arrival - stamp), seconds. Nil before the first block.
    var currentOffset: Double? { offset }

    /// A block of `frames` at the phone's rate (already 48 kHz) stamped `stampSeconds`, that arrived at host `arrival`.
    mutating func place(stampSeconds: Double, frames: Int, arrival: Double) -> Placement {
        let d = arrival - stampSeconds
        if let o = offset {
            let leak = max(0, stampSeconds - lastStamp) * Self.offsetLeakPerSecond
            offset = min(d, o + leak)
        } else { offset = d }
        lastStamp = stampSeconds
        let nominal = stampSeconds + (offset ?? d)
        if !started {
            started = true
            anchor = nominal
            written = frames
            return Placement(hostStart: nominal, outFrames: frames, reanchored: false)
        }
        let expected = anchor + Double(written) / Double(PhoneMicRules.rate)
        let err = nominal - expected      // positive: the stamps say it is later than we are: stretch
        if abs(err) > Self.reanchorSeconds {
            anchor = nominal - Double(written) / Double(PhoneMicRules.rate)
            let start = nominal
            written += frames
            return Placement(hostStart: start, outFrames: frames, reanchored: true)
        }
        var out = frames
        if abs(err) > Self.toleranceSeconds {
            let limit = max(1, Int(Double(frames) * Self.maxStretch))
            let wanted = Int((err * Double(PhoneMicRules.rate) * Self.gain).rounded())
            out = frames + max(-limit, min(limit, wanted))
        }
        written += out
        return Placement(hostStart: expected, outFrames: out, reanchored: false)
    }

    mutating func reset() { self = PhoneAudioAligner() }
}
