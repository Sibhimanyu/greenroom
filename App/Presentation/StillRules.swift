//
//  StillRules.swift
//  Greenroom
//
//  Stage S16 (sharp when still) and S17 (the connection check), docs/specs/stage-webrtc.md. The pure parts of the Mac
//  side: the "still" channel's header, reassembly and `motion` message, the console's words, and the connection check's
//  ping, probe, verdict and words. The Mac never judges whether the picture is still: the page does (it sees the raw
//  frames), and the Mac keeps a still until the page says `motion`. Foundation only, so the test target compiles this
//  file as it is.
//

import Foundation

// MARK: - Which picture wins

enum StillRules {
    /// A still larger than this, or wider or taller than `maxSide`, is refused.
    static let maxBytes = 16 * 1024 * 1024
    static let maxSide = 4096
    /// Chunks of a still are at most this big (the page cuts them; the Mac only counts).
    static let chunk = 16 * 1024

    /// The console's line while a still shows: the picture's own line (or the card's detail) and "sharp still".
    static func lineWithSharp(_ base: String, sharp: Bool) -> String {
        guard sharp else { return base }
        return base.isEmpty ? "sharp still" : base + " \u{00B7} sharp still"
    }

    /// What a still does when it arrives. `alone`: no video came (the page's encoder gave nothing), or a status card is still
    /// up after the presenter's new `hello`: the still is the picture itself, so the room, the console and the cards have one.
    enum Placement: Equatable { case drop, overVideo, alone }

    static func placement(videoHeld: Bool, hostSlideUp: Bool, cardUp: Bool, macSlideUp: Bool, hasVideo: Bool) -> Placement {
        if videoHeld || hostSlideUp { return .drop }
        if cardUp { return .alone }
        if macSlideUp { return .drop }
        return hasVideo ? .overVideo : .alone
    }

    /// Page to Mac on the `still` channel: the picture changed; the still goes and the video shows again.
    static func isMotion(_ text: String) -> Bool {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return false }
        return obj["type"] as? String == "motion"
    }
}

// MARK: - The still channel

/// The text that precedes a picture on the `still` channel: `{"type":"still","seq","w","h","bytes","mime"}`, then binary
/// chunks that add up to `bytes`.
struct StillHeader: Equatable {
    var seq: Int
    var width: Int
    var height: Int
    var bytes: Int
    var mime: String

    static func parse(_ text: String) -> StillHeader? {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              obj["type"] as? String == "still" else { return nil }
        func int(_ k: String) -> Int? { (obj[k] as? NSNumber)?.intValue }
        guard let seq = int("seq"), let w = int("w"), let h = int("h"), let n = int("bytes"),
              let mime = obj["mime"] as? String, mime == "image/png" || mime == "image/jpeg",
              w > 0, h > 0, w <= StillRules.maxSide, h <= StillRules.maxSide, n > 0, n <= StillRules.maxBytes else { return nil }
        return StillHeader(seq: seq, width: w, height: h, bytes: n, mime: mime)
    }
}

/// Puts a still back together. A new header drops a picture that was only half there (the page started again).
struct StillAssembler {
    enum Output: Equatable {
        case waiting
        case picture(StillHeader, Data)
        /// More bytes than the header said; the picture is dropped.
        case rejected
    }
    private var header: StillHeader?
    private var data = Data()

    mutating func begin(_ h: StillHeader) { header = h; data = Data() }
    mutating func reset() { header = nil; data = Data() }

    mutating func receive(_ chunk: Data) -> Output {
        guard let h = header else { return .waiting }
        data.append(chunk)
        if data.count > h.bytes { reset(); return .rejected }
        guard data.count == h.bytes else { return .waiting }
        defer { reset() }
        return .picture(h, data)
    }
}

// MARK: - The connection check (S17)

enum ConnectionCheckRules {
    enum Verdict: String, Equatable { case great, ok, weak }
    enum Path: String, Equatable {
        /// host to host: the same Wi-Fi or network.
        case sameNetwork = "same-network"
        /// srflx or relay: across the internet.
        case internet
    }

    /// Same numbers as the page (`Rules.CHECK`).
    static let greatMbps = 6.0, greatRttMs = 80.0
    static let weakMbps = 2.0, weakRttMs = 300.0

    /// Weak is judged first (a slow or laggy link is weak whatever else is true), then great, else OK.
    static func verdict(mbps: Double, rttMs: Double) -> Verdict {
        if mbps < weakMbps || rttMs > weakRttMs { return .weak }
        if mbps >= greatMbps && rttMs < greatRttMs { return .great }
        return .ok
    }

    struct Result: Equatable {
        var mbps: Double
        var rttMs: Double
        var path: Path
        var verdict: Verdict { ConnectionCheckRules.verdict(mbps: mbps, rttMs: rttMs) }
    }

    /// "18 Mbps" from 10 up, "4.2 Mbps" below.
    static func mbpsText(_ mbps: Double) -> String { mbps >= 10 ? "\(Int(mbps.rounded())) Mbps" : String(format: "%.1f Mbps", mbps) }
    static func pathText(_ p: Path) -> String { p == .sameNetwork ? "same Wi-Fi" : "over the internet" }

    /// The console's line: "Connection: great · 18 Mbps · same Wi-Fi".
    static func line(_ r: Result) -> String {
        "Connection: \(r.verdict.rawValue) \u{00B7} \(mbpsText(r.mbps)) \u{00B7} \(pathText(r.path))"
    }
    /// The session log's line.
    static func logLine(_ r: Result) -> String {
        "Connection check: \(r.verdict.rawValue), \(mbpsText(r.mbps)) up, round trip \(Int(r.rttMs.rounded())) ms, \(pathText(r.path))"
    }

    // Messages. `ping` and `check` ride on `control`; `probe` and `probeEnd` are text on the `probe` channel.
    static func pong(id: Int) -> String { StageControlWords.json(["type": "pong", "id": id]) }
    static func probeResult(id: Int, bytes: Int, ms: Double) -> String {
        StageControlWords.json(["type": "probeResult", "id": id, "bytes": bytes, "ms": Int(ms.rounded())])
    }

    enum ProbeMessage: Equatable { case begin(Int), end(Int) }
    static func parseProbe(_ text: String) -> ProbeMessage? {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = obj["type"] as? String, let id = (obj["id"] as? NSNumber)?.intValue else { return nil }
        switch type {
        case "probe": return .begin(id)
        case "probeEnd": return .end(id)
        default: return nil
        }
    }

    /// `{"type":"check","mbps","rtt","path"}` from the page; nil when a number is missing or silly.
    static func parseCheck(_ obj: [String: Any]) -> Result? {
        guard let mbps = (obj["mbps"] as? NSNumber)?.doubleValue, let rtt = (obj["rtt"] as? NSNumber)?.doubleValue,
              mbps >= 0, mbps < 100_000, rtt >= 0, rtt < 600_000,
              let path = (obj["path"] as? String).flatMap(Path.init(rawValue:)) else { return nil }
        return Result(mbps: mbps, rttMs: rtt, path: path)
    }
}

/// Counts the filler the page sends on the `probe` channel: from the first byte to the last, so the speed is what the link
/// carried, not how fast the page could fill its own buffer.
struct ConnectionProbe: Equatable {
    private var id: Int?
    private var bytes = 0
    private var first: Double?
    private var last: Double?

    mutating func begin(id: Int) { self = ConnectionProbe(); self.id = id }
    mutating func received(bytes n: Int, now: Double) {
        guard id != nil else { return }
        if first == nil { first = now }
        last = now; bytes += n
    }
    /// The count for the probe `id`, or nil when it is not the one in progress. Milliseconds are at least 1.
    mutating func finish(id wanted: Int) -> (bytes: Int, ms: Double)? {
        guard id == wanted else { return nil }
        defer { self = ConnectionProbe() }
        let ms = max(1, ((last ?? 0) - (first ?? 0)) * 1000)
        return (bytes, ms)
    }
    static func mbps(bytes: Int, ms: Double) -> Double { Double(bytes) * 8 / 1000 / max(1, ms) }
}
