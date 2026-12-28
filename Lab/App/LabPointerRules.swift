//
//  LabPointerRules.swift
//
//  Where the tester's pointer was during a take (docs/specs/lab.md R42). The helper logs every move in 0..1 display
//  coordinates; the host keeps at most 10 a second per device on the take clock, and every click with its button, in
//  `Take N.<Device>.pointer.json` (parallel arrays, so an hour of pointer is a small file). While the take runs the same
//  data is appended to `.pointer.jsonl`, one JSON object per line, so a crash loses at most the last few seconds and
//  `LabCrashRecovery` can finish the file. `events.json` (clicks and keys, `RecordingEvents`) is not touched.
//  Foundation only; tested in Lab/Tests/LabPointerRulesTests.swift.
//
import Foundation

struct LabPointerClick: Equatable {
    var t: Int
    var x: Double
    var y: Double
    var button: String
}

/// One device's pointer over one take. `t` is milliseconds into the take (pauses removed), with `x` and `y` in 0 to 1,
/// top-left origin.
struct LabPointerTrack: Equatable {
    var t: [Int] = []
    var x: [Double] = []
    var y: [Double] = []
    var clicks: [LabPointerClick] = []

    var isEmpty: Bool { t.isEmpty && clicks.isEmpty }
    var count: Int { t.count }
}

enum LabPointerRules {
    /// The least time between two kept positions: 10 a second.
    static let minGapMs = 100
    /// The final file's version.
    static let version = 1

    /// The sampling rule: keep a position when none was kept yet, or at least `minGapMs` after the last kept one.
    static func shouldKeep(lastKeptMs: Int?, atMs: Int, minGapMs: Int = LabPointerRules.minGapMs) -> Bool {
        guard let lastKeptMs else { return true }
        return atMs - lastKeptMs >= minGapMs
    }

    /// 0 to 1, four decimals: a hundredth of a pixel on a 4K screen is more than the pointer needs.
    static func rounded(_ v: Double) -> Double { (min(max(v, 0), 1) * 10_000).rounded() / 10_000 }

    // MARK: Live lines

    /// `{"k":"m","t":1200,"x":0.5,"y":0.25}` for a position, `{"k":"c",...,"b":"left"}` for a click.
    static func line(position t: Int, x: Double, y: Double) -> Data? {
        encodeLine(["k": "m", "t": t, "x": rounded(x), "y": rounded(y)])
    }

    static func line(click: LabPointerClick) -> Data? {
        encodeLine(["k": "c", "t": click.t, "x": rounded(click.x), "y": rounded(click.y), "b": click.button])
    }

    private static func encodeLine(_ object: [String: Any]) -> Data? {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        data.append(UInt8(ascii: "\n"))
        return data
    }

    /// Reads a `.pointer.jsonl`; a line that does not parse (the last one of a crash) is skipped.
    static func parseLines(_ data: Data) -> LabPointerTrack {
        var track = LabPointerTrack()
        for raw in data.split(separator: UInt8(ascii: "\n")) {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(raw))) as? [String: Any],
                  let kind = o["k"] as? String, let t = (o["t"] as? NSNumber)?.intValue,
                  let x = (o["x"] as? NSNumber)?.doubleValue, let y = (o["y"] as? NSNumber)?.doubleValue else { continue }
            if kind == "m" { track.t.append(t); track.x.append(x); track.y.append(y) }
            else if kind == "c" { track.clicks.append(LabPointerClick(t: t, x: x, y: y, button: o["b"] as? String ?? "left")) }
        }
        return sorted(track)
    }

    /// Samples and clicks in time order (a recovered file can interleave two sources).
    static func sorted(_ track: LabPointerTrack) -> LabPointerTrack {
        var out = track
        let order = track.t.indices.sorted { track.t[$0] < track.t[$1] }
        if order != Array(track.t.indices) {
            out.t = order.map { track.t[$0] }; out.x = order.map { track.x[$0] }; out.y = order.map { track.y[$0] }
        }
        out.clicks = track.clicks.sorted { $0.t < $1.t }
        return out
    }

    // MARK: Final file

    /// `{"v":1,"t":[...],"x":[...],"y":[...],"clicks":{"t":[...],"x":[...],"y":[...],"button":[...]}}`
    static func encode(_ track: LabPointerTrack) -> Data? {
        let object: [String: Any] = [
            "v": version, "t": track.t, "x": track.x.map(rounded), "y": track.y.map(rounded),
            "clicks": ["t": track.clicks.map(\.t), "x": track.clicks.map { rounded($0.x) }, "y": track.clicks.map { rounded($0.y) },
                       "button": track.clicks.map(\.button)] as [String: Any],
        ]
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func decode(_ data: Data) -> LabPointerTrack? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let t = o["t"] as? [Int], let x = o["x"] as? [Double], let y = o["y"] as? [Double],
              t.count == x.count, t.count == y.count else { return nil }
        var track = LabPointerTrack(t: t, x: x, y: y)
        if let c = o["clicks"] as? [String: Any], let ct = c["t"] as? [Int], let cx = c["x"] as? [Double], let cy = c["y"] as? [Double],
           ct.count == cx.count, ct.count == cy.count {
            let buttons = c["button"] as? [String] ?? []
            for i in ct.indices { track.clicks.append(LabPointerClick(t: ct[i], x: cx[i], y: cy[i], button: i < buttons.count ? buttons[i] : "left")) }
        }
        return track
    }
}

/// What the recorder keeps of one device's pointer while a take runs: the sampling rule applied, the track so far, and the live
/// lines not yet appended to the `.jsonl`. A value type so it can be tested without a recorder.
struct LabPointerSampler: Equatable {
    private(set) var track = LabPointerTrack()
    private var lastKeptMs: Int?
    private var pending = Data()

    mutating func move(atMs ms: Int, x: Double, y: Double) {
        guard x.isFinite, y.isFinite, LabPointerRules.shouldKeep(lastKeptMs: lastKeptMs, atMs: ms) else { return }
        lastKeptMs = ms
        track.t.append(ms); track.x.append(LabPointerRules.rounded(x)); track.y.append(LabPointerRules.rounded(y))
        if let line = LabPointerRules.line(position: ms, x: x, y: y) { pending.append(line) }
    }

    mutating func click(atMs ms: Int, x: Double, y: Double, button: String?) {
        let click = LabPointerClick(t: ms, x: x, y: y, button: button ?? "left")
        track.clicks.append(click)
        if let line = LabPointerRules.line(click: click) { pending.append(line) }
    }

    /// The lines since the last call (to append to the `.jsonl`).
    mutating func takePending() -> Data { defer { pending = Data() }; return pending }
}

/// The file runner: append live, finish at stop, read back (the `.jsonl` of a take that never finished, too).
enum LabPointerStore {
    /// Appends lines to `Take N.<Device>.pointer.jsonl`, creating it when needed.
    @discardableResult
    static func append(_ lines: Data, device: String, for take: URL) -> Bool {
        guard !lines.isEmpty else { return true }
        let url = LabTakeFiles.pointerURL(device: device, for: take, live: true)
        if !FileManager.default.fileExists(atPath: url.path) { return (try? lines.write(to: url, options: .atomic)) != nil }
        guard let handle = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        return (try? handle.write(contentsOf: lines)) != nil
    }

    /// Writes the final file from `track` (the `.jsonl` when `track` is nil: a take cut short) and removes the `.jsonl`.
    /// Nothing recorded, nothing written.
    @discardableResult
    static func finish(_ track: LabPointerTrack?, device: String, for take: URL) -> LabPointerTrack {
        let live = LabTakeFiles.pointerURL(device: device, for: take, live: true)
        var all = track ?? LabPointerTrack()
        if track == nil, let data = try? Data(contentsOf: live) { all = LabPointerRules.parseLines(data) }
        guard !all.isEmpty else { try? FileManager.default.removeItem(at: live); return LabPointerTrack() }
        // As in `LabEventStore.finish`: the live file goes only once the final one is on disk.
        if let data = LabPointerRules.encode(all),
           (try? data.write(to: LabTakeFiles.pointerURL(device: device, for: take), options: .atomic)) != nil { try? FileManager.default.removeItem(at: live) }
        return all
    }

    static func load(device: String, for take: URL) -> LabPointerTrack? {
        if let data = try? Data(contentsOf: LabTakeFiles.pointerURL(device: device, for: take)), let t = LabPointerRules.decode(data) { return t }
        if let data = try? Data(contentsOf: LabTakeFiles.pointerURL(device: device, for: take, live: true)) {
            let t = LabPointerRules.parseLines(data)
            return t.isEmpty ? nil : t
        }
        return nil
    }
}
