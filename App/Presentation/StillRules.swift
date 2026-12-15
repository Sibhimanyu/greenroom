//
//  StillRules.swift
//  Greenroom
//
//  Stage S16 (sharp when still) and S17 (the connection check), docs/specs/stage-webrtc.md. The pure parts of the Mac
//  side: the "still" channel's header and reassembly, the 64x36 signature that tells "the same picture" from "a
//  different one", which picture wins in the screen slot, and the connection check's ping, probe, verdict and words.
//  Foundation only, so the test target compiles this file as it is. The thresholds below equal the page's `STILL` in
//  server/short-link/site/present/rules.js; change both together.
//

import Foundation

// MARK: - A picture's signature

/// A picture shrunk to 64x36 grey values. Two signatures say whether it is still the same picture: video that went through
/// H.264 differs from the lossless still by a little noise everywhere, a typed word or a new slide by a lot in some cells,
/// a mouse cursor by next to nothing.
struct StillSignature: Equatable {
    static let width = 64, height = 36
    let luma: [UInt8]

    init?(luma: [UInt8]) {
        guard luma.count == Self.width * Self.height else { return nil }
        self.luma = luma
    }

    /// From RGBA (or BGRA; the weights below are for RGBA, and grey content reads the same) pixels of any size: each
    /// signature cell is the average grey of its block of pixels.
    static func make(rgba: [UInt8], width w: Int, height h: Int, rowBytes: Int) -> StillSignature? {
        guard w >= width, h >= height, rowBytes >= w * 4, rgba.count >= rowBytes * h else { return nil }
        var out = [UInt8](repeating: 0, count: width * height)
        for cy in 0..<height {
            let y0 = cy * h / height, y1 = max(y0 + 1, (cy + 1) * h / height)
            for cx in 0..<width {
                let x0 = cx * w / width, x1 = max(x0 + 1, (cx + 1) * w / width)
                var sum = 0
                for y in y0..<y1 {
                    var i = y * rowBytes + x0 * 4
                    for _ in x0..<x1 {
                        sum += (299 * Int(rgba[i]) + 587 * Int(rgba[i + 1]) + 114 * Int(rgba[i + 2])) / 1000
                        i += 4
                    }
                }
                out[cy * width + cx] = UInt8(min(255, sum / ((y1 - y0) * (x1 - x0))))
            }
        }
        return StillSignature(luma: out)
    }

    /// The mean absolute difference per cell (0...255), and how many cells differ by more than `StillRules.cellDelta`.
    func difference(to other: StillSignature) -> (mean: Double, cells: Int) {
        var total = 0, cells = 0
        for i in 0..<luma.count {
            let d = abs(Int(luma[i]) - Int(other.luma[i]))
            total += d
            if d > StillRules.cellDelta { cells += 1 }
        }
        return (Double(total) / Double(luma.count), cells)
    }

    /// A different picture (not just noise, not just a cursor).
    func differs(from other: StillSignature) -> Bool {
        let d = difference(to: other)
        return d.mean >= StillRules.meanMax || d.cells > StillRules.cellsMax
    }
}

// MARK: - Which picture wins

enum StillRules {
    /// Same numbers as the page (`Rules.STILL`).
    static let meanMax = 1.5
    static let cellDelta = 24
    static let cellsMax = 3
    /// While a still shows, a video frame is compared with it at most this often (seconds).
    static let checkEvery = 0.1
    /// A still larger than this, or wider or taller than `maxSide`, is refused.
    static let maxBytes = 16 * 1024 * 1024
    static let maxSide = 4096
    /// Chunks of a still are at most this big (the page cuts them; the Mac only counts).
    static let chunk = 16 * 1024

    /// A video frame arrives while a still shows: the still stays only while the frame is the same picture (the same
    /// aspect, and a signature that is not different). Motion resumes the moment this says false.
    static func keepStill(still: StillSignature, stillSize: CGSize, frame: StillSignature, frameSize: CGSize) -> Bool {
        guard stillSize.width > 0, stillSize.height > 0, frameSize.width > 0, frameSize.height > 0 else { return false }
        let a = stillSize.width / stillSize.height, b = frameSize.width / frameSize.height
        if abs(a / b - 1) > 0.02 { return false }
        return !still.differs(from: frame)
    }

    /// Time to look at this video frame (throttle), `last` and `now` in seconds.
    static func checkDue(last: Double, now: Double) -> Bool { now - last >= checkEvery - 0.001 }

    /// The console's line while a still shows: the picture's own line (or the card's detail) and "sharp still".
    static func lineWithSharp(_ base: String, sharp: Bool) -> String {
        guard sharp else { return base }
        return base.isEmpty ? "sharp still" : base + " \u{00B7} sharp still"
    }

    /// Mac to page on the `still` channel: the still was dropped (motion, or it was stale); send it again if the picture is still.
    static let droppedMessage = #"{"type":"stillDropped"}"#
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
