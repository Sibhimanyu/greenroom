//
//  LabObserverPointerRules.swift
//
//  The observer's laser pointer on the host side (PROTOCOL.md 6.18): where on the tester's screen the cursor is, how often
//  it is sent (30 a second at most, newest wins), and how the player redraws it from the take. The fade rule itself is
//  `PointerTrail` (the helper's, compiled in place), so the player shows what the tester saw. Pure; tested in
//  Lab/Tests/LabObserverPointerTests.swift.
//
import CoreGraphics
import Foundation

enum LabObserverPointerRules {
    static let sendGap = 1.0 / 30

    /// Why a `pointer.*` message cannot go to the device, nil when it can. Written to lab.log.
    static func dropReason(sessionRunning: Bool, preview: Bool, capable: Bool) -> String? {
        if !sessionRunning { return "no session running" }
        if preview { return "the session is a preview" }
        if !capable { return "the device does not list the pointer capability" }
        return nil
    }

    /// A point of the view, mapped through the letterboxed picture to 0...1 of the tester's display (top-left origin, y
    /// down, as in a flipped view). nil on the black bars or with no picture.
    static func unit(_ point: CGPoint, picture: CGRect) -> (x: Double, y: Double)? {
        guard picture.width > 0, picture.height > 0,
              point.x >= picture.minX, point.x <= picture.maxX, point.y >= picture.minY, point.y <= picture.maxY else { return nil }
        return (Double((point.x - picture.minX) / picture.width), Double((point.y - picture.minY) / picture.height))
    }

    /// The take's file name for a device's observer pointer: `Take N.<Device>.observer.pointer.json`, the tester pointer's
    /// own format (`LabPointerStore`), so crash recovery finishes it the same way.
    static func storeName(device folderName: String) -> String { "\(folderName).observer" }

    /// What was on the tester's screen `atMs` into the take. `offs`: when the tool was turned off.
    static func trail(_ track: LabPointerTrack, offs: [Int], atMs: Int) -> PointerTrail {
        var trail = PointerTrail()
        let from = atMs - Int(PointerTrail.idleSeconds * 1000)
        let cleared = offs.filter { $0 <= atMs }.max() ?? Int.min
        var clicks = track.clicks.filter { $0.t <= atMs && $0.t >= from && $0.t > cleared }[...]
        for i in track.t.indices where track.t[i] <= atMs && track.t[i] >= from && track.t[i] > cleared {
            while let c = clicks.first, c.t <= track.t[i] { trail.click(x: c.x, y: c.y, at: Double(c.t) / 1000); clicks = clicks.dropFirst() }
            trail.move(x: track.x[i], y: track.y[i], at: Double(track.t[i]) / 1000)
        }
        for c in clicks { trail.click(x: c.x, y: c.y, at: Double(c.t) / 1000) }
        return trail
    }

    /// Where the dot was on screen, for the player's lane.
    static func spans(_ track: LabPointerTrack, offs: [Int]) -> [(start: Int, end: Int)] {
        let idle = Int(PointerTrail.idleSeconds * 1000)
        var out: [(start: Int, end: Int)] = []
        for t in (track.t + track.clicks.map(\.t)).sorted() {
            let end = min(t + idle, offs.filter { $0 >= t }.min() ?? Int.max)
            if let last = out.last, t <= last.end { out[out.count - 1].end = max(last.end, end) }
            else { out.append((t, end)) }
        }
        return out
    }
}

/// At most one position every `sendGap`: the first goes at once, later ones within the gap replace each other and the
/// newest goes when the gap ends, so the dot comes to rest where the cursor did.
struct LabPointerCoalescer: Equatable {
    private var lastSent: Double?
    private var pending: CGPoint?

    enum Outcome: Equatable {
        case send(CGPoint)
        /// Held: call `flush` after this many seconds.
        case wait(Double)
        /// Held: a flush is already due.
        case held
    }

    mutating func offer(_ point: CGPoint, at now: Double) -> Outcome {
        if pending == nil, lastSent.map({ now - $0 >= LabObserverPointerRules.sendGap }) ?? true {
            lastSent = now
            return .send(point)
        }
        let first = pending == nil
        pending = point
        return first ? .wait(max(0, (lastSent ?? now) + LabObserverPointerRules.sendGap - now)) : .held
    }

    mutating func flush(at now: Double) -> CGPoint? {
        guard let p = pending else { return nil }
        pending = nil; lastSent = now
        return p
    }

    /// The tool went off, or a click said where the pointer is: nothing held is sent.
    mutating func reset() { pending = nil }
}

/// What the running take keeps of the observer's pointer, one device at a time.
struct LabObserverPointerLog {
    let take: URL
    let folderNames: [String: String]   // device id -> folder name
    private var samplers: [String: LabPointerSampler] = [:]

    init(take: URL, folderNames: [String: String]) {
        self.take = take
        self.folderNames = folderNames
    }

    mutating func move(device: String, atMs: Int, x: Double, y: Double) {
        guard folderNames[device] != nil else { return }
        samplers[device, default: LabPointerSampler()].move(atMs: atMs, x: x, y: y)
    }

    mutating func click(device: String, atMs: Int, x: Double, y: Double) {
        guard folderNames[device] != nil else { return }
        samplers[device, default: LabPointerSampler()].click(atMs: atMs, x: x, y: y, button: "left")
    }

    /// Appends the new lines to each `.pointer.jsonl`.
    mutating func flush() {
        for (device, name) in folderNames {
            guard let lines = samplers[device]?.takePending(), !lines.isEmpty else { continue }
            LabPointerStore.append(lines, device: LabObserverPointerRules.storeName(device: name), for: take)
        }
    }

    mutating func finish() {
        flush()
        for (device, name) in folderNames {
            guard let sampler = samplers[device] else { continue }
            LabPointerStore.finish(sampler.track, device: LabObserverPointerRules.storeName(device: name), for: take)
        }
        samplers = [:]
    }
}
