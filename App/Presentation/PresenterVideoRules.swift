//
//  PresenterVideoRules.swift
//  Greenroom
//
//  Steady video over the data link (docs/specs/stage-webrtc.md S15). The presenter page encodes the shared picture as
//  H.264 (WebCodecs, fixed bitrate) and sends it on the reliable data channel "video"; this file is the pure part of
//  the Mac side: the message header, putting chunks back into frames (a lost or out-of-order chunk drops the frame and
//  asks for a key frame), the numbers behind the console's "Presenter" line for this path, and the words. Foundation
//  only; the tests compile this file as it is. The decoder is `WifiCamDecoder`, the same one the phone camera uses.
//

import Foundation

/// Which road the presenter's picture is on right now.
enum PresenterVideoPath: String, Equatable {
    /// The WebRTC media track: the browser's encoder adapts (frames, resolution) to the link.
    case track
    /// Steady H.264 over the data channel: fixed picture size, the page drops frames before pixels.
    case data

    /// What the console and the log call it.
    var word: String { self == .data ? "steady" : "adaptive" }
}

enum PresenterVideoWire {
    /// seq u32, flags u8 (bit 0 = key frame), reserved u8, chunk index u16, timestamp u64 (microseconds), total frame length u32; big-endian.
    static let headerSize = 20
    /// One data channel message, header included (the same 16 KB the slides and the upload use).
    static let maxMessage = 16 * 1024
    /// A frame larger than this is refused (a key frame of a 1080p screen at 5 Mbps is a few hundred KB).
    static let maxFrame = 8 * 1024 * 1024

    struct Chunk: Equatable {
        var seq: UInt32
        var key: Bool
        var index: Int
        var timestampMicros: UInt64
        var total: Int
        var payload: Data
    }

    static func parse(_ data: Data) -> Chunk? {
        guard data.count > headerSize else { return nil }
        let b = [UInt8](data.prefix(headerSize))
        func u32(_ at: Int) -> UInt32 { (UInt32(b[at]) << 24) | (UInt32(b[at + 1]) << 16) | (UInt32(b[at + 2]) << 8) | UInt32(b[at + 3]) }
        let ts = (UInt64(u32(8)) << 32) | UInt64(u32(12))
        return Chunk(seq: u32(0), key: b[4] & 1 != 0, index: Int(b[6]) << 8 | Int(b[7]), timestampMicros: ts, total: Int(u32(16)),
                     payload: data.dropFirst(headerSize))
    }

    static func pack(_ c: Chunk) -> Data {
        var d = Data()
        func put32(_ v: UInt32) { for s in stride(from: 24, through: 0, by: -8) { d.append(UInt8((v >> UInt32(s)) & 0xFF)) } }
        put32(c.seq); d.append(c.key ? 1 : 0); d.append(0); d.append(UInt8((c.index >> 8) & 0xFF)); d.append(UInt8(c.index & 0xFF))
        put32(UInt32(truncatingIfNeeded: c.timestampMicros >> 32)); put32(UInt32(truncatingIfNeeded: c.timestampMicros))
        put32(UInt32(truncatingIfNeeded: c.total))
        d.append(c.payload)
        return d
    }

    /// One frame as the messages the page would send (used by the tests and the harness).
    static func messages(seq: UInt32, key: Bool, timestampMicros: UInt64, frame: Data) -> [Data] {
        let per = maxMessage - headerSize
        return stride(from: 0, to: frame.count, by: per).enumerated().map { i, start in
            pack(Chunk(seq: seq, key: key, index: i, timestampMicros: timestampMicros, total: frame.count,
                       payload: frame.subdata(in: start..<min(start + per, frame.count))))
        }
    }

    // Text on the video channel.
    /// Mac to page: send a key frame now.
    static let keyframeMessage = #"{"type":"keyframe"}"#
    /// Mac to page: this stream cannot be decoded here; use the media track.
    static let unusableMessage = #"{"type":"unusable"}"#
}

/// Puts chunks back into frames. The channel is ordered and reliable, so loss is rare (a closed-and-reopened channel, a page
/// bug), but anything wrong drops the frame and everything after it until the next key frame, and says so.
struct PresenterVideoAssembler {
    struct Frame: Equatable {
        var seq: UInt32
        var key: Bool
        var timestampMicros: UInt64
        var data: Data
    }
    enum Reason: String, Equatable {
        case gap = "a frame was missing"
        case incomplete = "a frame ended early"
        case lostChunk = "a chunk was missing or out of order"
        case oversize = "a frame was too large"
        case deltaBeforeKey = "a delta frame came before a key frame"
    }
    enum Output: Equatable {
        /// More chunks are needed (or the chunk belongs to a frame already dropped).
        case waiting
        case frame(Frame)
        /// The frame (and what follows until a key frame) is dropped: ask the page for a key frame.
        case dropped(Reason)
    }

    private struct Current {
        var seq: UInt32, key: Bool, timestamp: UInt64, total: Int
        var data = Data()
        var nextIndex = 0
    }
    private var current: Current?
    private var lastSeq: UInt32?
    private(set) var waitingForKey = true
    private(set) var drops = 0

    /// A new stream (a new config, a new channel): nothing is kept.
    mutating func reset() { current = nil; lastSeq = nil; waitingForKey = true }

    mutating func receive(_ c: PresenterVideoWire.Chunk) -> Output {
        if c.index == 0 {
            // A new frame. If the last one never finished, or a number was skipped, everything until a key frame is suspect.
            var noted: Reason?
            if current != nil { noted = .incomplete }
            if let last = lastSeq, c.seq != last &+ 1 { noted = noted ?? .gap }
            lastSeq = c.seq
            current = nil
            if c.total <= 0 || c.total > PresenterVideoWire.maxFrame { return drop(.oversize) }
            if noted != nil { waitingForKey = true; drops += 1 }
            current = Current(seq: c.seq, key: c.key, timestamp: c.timestampMicros, total: c.total)
            let result = append(c)
            guard let noted else { return result }
            switch result {
            case .waiting, .dropped(.deltaBeforeKey): return .dropped(noted)   // a key frame that completes still decodes
            default: return result
            }
        }
        guard let cur = current else { return .waiting }   // the rest of a frame that was already dropped
        guard cur.seq == c.seq, cur.nextIndex == c.index else { current = nil; return drop(.lostChunk) }
        return append(c)
    }

    /// Adds the chunk to the frame being built and completes it when it is whole.
    private mutating func append(_ c: PresenterVideoWire.Chunk) -> Output {
        guard var cur = current else { return .waiting }
        cur.data.append(c.payload)
        cur.nextIndex = c.index + 1
        if cur.data.count > cur.total { current = nil; return drop(.lostChunk) }
        guard cur.data.count == cur.total else { current = cur; return .waiting }
        current = nil
        if waitingForKey {
            guard cur.key else { drops += 1; return .dropped(.deltaBeforeKey) }
            waitingForKey = false
        }
        return .frame(Frame(seq: cur.seq, key: cur.key, timestampMicros: cur.timestamp, data: cur.data))
    }

    private mutating func drop(_ why: Reason) -> Output {
        waitingForKey = true; drops += 1
        return .dropped(why)
    }
}

/// Counts what the decoder handed to the feed, so the console and the log can say size, rate and speed for the data path
/// the way inbound-rtp does for the track path.
struct PresenterDataStats: Equatable {
    struct Sample: Equatable {
        var width: Int, height: Int
        var fps: Double
        var kbps: Double
        var dropped: Int
        var keyRequests: Int
    }
    private var frames = 0, bytes = 0, dropped = 0, keyRequests = 0
    private var width = 0, height = 0
    private var since: Double?

    mutating func frameReceived(bytes n: Int) { frames += 1; bytes += n }
    mutating func pictureShown(width w: Int, height h: Int) { width = w; height = h }
    mutating func frameDropped() { dropped += 1 }
    mutating func keyRequested() { keyRequests += 1 }

    /// The numbers since the last call; nil the first time (it only starts the clock), when nothing arrived, and when less than
    /// `minSeconds` have passed (the counts keep adding up, so a short first interval never reports "135 fps"). The rate is never
    /// above the 60 fps the page is asked for: a burst of frames that waited in the channel is not a frame rate.
    static let minSeconds = 1.0, maxFPS = 60.0
    mutating func take(now: Double) -> Sample? {
        guard let start = since else { since = now; frames = 0; bytes = 0; dropped = 0; keyRequests = 0; return nil }
        let s = now - start
        guard s >= Self.minSeconds else { return nil }
        defer { frames = 0; bytes = 0; dropped = 0; keyRequests = 0; since = now }
        guard frames > 0, width > 0 else { return nil }
        return Sample(width: width, height: height, fps: min(Self.maxFPS, Double(frames) / s), kbps: Double(bytes) * 8 / 1000 / s, dropped: dropped, keyRequests: keyRequests)
    }

    mutating func reset() { self = PresenterDataStats() }
}

enum PresenterVideoWords {
    /// The session-log line for the data path (prefix "Presenter video:").
    static func dataLogLine(_ s: PresenterDataStats.Sample, kbpsText: String, page: StagePageStats?) -> String {
        var parts = ["got \(s.width)x\(s.height)@\(Int(s.fps.rounded())) \(kbpsText)", "dropped \(s.dropped)", "key requests \(s.keyRequests)"]
        if let p = page, p.width > 0 {
            var sent = "sent \(p.width)x\(p.height)@\(Int(p.fps.rounded()))"
            if p.limit == "bandwidth" { sent += " backed up" }
            if p.sentKbps > 0 { sent += String(format: " %.1f Mbps", p.sentKbps / 1000) }
            if !p.encoder.isEmpty { sent += " encoder " + p.encoder }
            parts.append(sent)
            if let c = p.captureWords { parts.append(c) }
        }
        parts.append("data link (\(PresenterVideoPath.data.word))")
        return "Presenter video: " + parts.joined(separator: ", ")
    }
    static func pathLine(_ path: PresenterVideoPath, detail: String? = nil) -> String {
        "Presenter video: path is \(path == .data ? "the data link" : "the media track") (\(path.word))" + (detail.map { ", " + $0 } ?? "")
    }
}
