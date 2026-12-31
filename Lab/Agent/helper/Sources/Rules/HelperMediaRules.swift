//
//  HelperMediaRules.swift
//
//  The pure rules of what the helper sends: where the picture size lands, how an avcC record and a codec string
//  come from an SPS, and how microphone buffers become exact 20 ms Opus blocks.
//
import Foundation

enum VideoSizeRules {
    /// The size the picture is kept at: the long edge no more than `maxDimension`, both edges even (H.264 wants
    /// that), never larger than the source. `maxDimension` nil or 0 keeps the native size.
    static func fit(width: Int, height: Int, maxDimension: Int?) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (2, 2) }
        var scale = 1.0
        if let m = maxDimension, m > 0 { scale = min(1, Double(m) / Double(max(width, height))) }
        let w = max(2, Int((Double(width) * scale).rounded()) & ~1)
        let h = max(2, Int((Double(height) * scale).rounded()) & ~1)
        return (w, h)
    }

    static let defaultFPS = 30
    static func clampedFPS(_ fps: Int?) -> Int { min(60, max(1, fps ?? defaultFPS)) }
    /// A preview is slow and small whatever was asked (the service clamps the same way).
    static func previewFPS(_ fps: Int?) -> Int { min(5, max(1, fps ?? 3)) }
    static func previewDimension(_ side: Int?) -> Int { min(960, side ?? 640) }
}

enum HelperAVCC {
    /// An AVCDecoderConfigurationRecord from SPS and PPS NAL units (with their header byte), the inverse of
    /// `WifiCamWire.parseAVCC` and of `build_avcc` in Lab/Agent/src/media.rs.
    static func build(sps: [Data], pps: [Data], nalLengthSize: Int = 4) -> Data? {
        guard let first = sps.first, first.count >= 4, !pps.isEmpty, sps.count <= 31, pps.count <= 255, (1...4).contains(nalLengthSize) else { return nil }
        let f = [UInt8](first)
        var out: [UInt8] = [1, f[1], f[2], f[3], 0xFC | UInt8(nalLengthSize - 1), 0xE0 | UInt8(sps.count)]
        for s in sps { out += [UInt8(s.count >> 8), UInt8(s.count & 0xFF)] + [UInt8](s) }
        out.append(UInt8(pps.count))
        for p in pps { out += [UInt8(p.count >> 8), UInt8(p.count & 0xFF)] + [UInt8](p) }
        return Data(out)
    }

    /// The WebCodecs / RFC 6381 string: `avc1.` + profile, constraint flags and level as three hex bytes.
    static func codecString(sps: Data) -> String? {
        guard sps.count >= 4 else { return nil }
        let b = [UInt8](sps)
        return String(format: "avc1.%02x%02x%02x", b[1], b[2], b[3])
    }
}

/// Turns microphone buffers (any length, mono 48 kHz floats) into exact 20 ms blocks, each stamped with the capture
/// time of its first sample. A gap or overlap in the incoming stamps (a stall, a device change) drops what was waiting
/// and starts again at the new stamp, so a block's time is never a lie by more than a few milliseconds.
struct OpusBlocker {
    static let blockFrames = 960   // 20 ms at 48 kHz (PhoneMicRules.rate)
    static let reanchorSeconds = 0.05

    /// Interleaved channels: a block is `blockFrames` frames of each.
    var channels = 1
    private var pending: [Float] = []
    /// Host-time seconds of `pending[0]`; nil while empty.
    private var pendingStart: Double?

    mutating func push(_ samples: [Float], hostSeconds: Double) -> [(block: [Float], hostSeconds: Double)] {
        guard !samples.isEmpty else { return [] }
        let rate = Double(PhoneMicRules.rate)
        if let start = pendingStart {
            let expected = start + Double(pending.count / channels) / rate
            if abs(hostSeconds - expected) > Self.reanchorSeconds {
                pending.removeAll(keepingCapacity: true)
                pendingStart = hostSeconds
            }
        } else {
            pendingStart = hostSeconds
        }
        pending.append(contentsOf: samples)
        var out: [(block: [Float], hostSeconds: Double)] = []
        var start = pendingStart ?? hostSeconds
        let size = Self.blockFrames * channels
        while pending.count >= size {
            out.append((Array(pending[0..<size]), start))
            pending.removeFirst(size)
            start += Double(Self.blockFrames) / rate
        }
        pendingStart = pending.isEmpty ? nil : start
        return out
    }

    mutating func reset() { pending.removeAll(); pendingStart = nil }
}

/// Whether the tester is talking, from how loud the microphone is: on at once, off after a short quiet.
struct VoiceGate {
    static let loud: Float = 0.02
    static let quietSeconds = 0.8
    private var speaking = false
    private var lastLoud = 0.0

    /// The new answer when it changed, else nil.
    mutating func push(_ samples: [Float], at seconds: Double) -> Bool? {
        guard !samples.isEmpty else { return nil }
        let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
        if rms >= Self.loud { lastLoud = seconds }
        let now = rms >= Self.loud || (speaking && seconds - lastLoud < Self.quietSeconds)
        if now == speaking { return nil }
        speaking = now
        return now
    }
}
