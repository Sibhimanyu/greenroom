//
//  LabClockRules.swift
//
//  Putting the agent's clock on the host's take clock (docs/specs/lab.md R35, Lab/Agent/PROTOCOL.md section 10).
//  The agent stamps frames, audio blocks and input events in microseconds since its own process started. The host
//  pings once a second, turns each exchange into an offset (NTP's formulae), trusts the exchange with the least round
//  trip of the last 16 (queueing only adds delay, the idea `PhoneAudioAligner` uses) and follows a real drift by letting
//  the reported offset move by at most 200 ppm, i.e. 200 us for each second that passed.
//  Mirror of Lab/Agent/src/clock.rs (`Sample`, `OffsetEstimator`, `PingTracker`). Pure: Foundation only.
//
import Foundation

struct LabClockSample: Equatable {
    /// Agent clock minus host clock, microseconds.
    var offsetUs: Int64
    /// Round trip minus the agent's processing time.
    var rttUs: UInt64

    /// `t1` and `t4` are host microseconds (ping sent, pong read), `t2` and `t3` agent microseconds (ping read, pong sent).
    /// Nil for an exchange that cannot be true (time running backwards, processing longer than the trip).
    static func exchange(t1: UInt64, t2: UInt64, t3: UInt64, t4: UInt64) -> LabClockSample? {
        guard t4 >= t1, t3 >= t2 else { return nil }
        let trip = t4 - t1, processing = t3 - t2
        guard trip >= processing else { return nil }
        // Microsecond stamps are far below 2^62, so plain Int64 arithmetic cannot overflow.
        let offset = ((Int64(t2) - Int64(t1)) + (Int64(t3) - Int64(t4))) / 2
        return LabClockSample(offsetUs: offset, rttUs: trip - processing)
    }
}

struct LabOffsetEstimator {
    static let capacity = 16
    /// How far the reported offset may move: 200 us per second (200 ppm).
    static let creepPerSecond = 200.0 / 1_000_000
    /// A difference bigger than this is a step, not a drift: the reported offset jumps.
    static let reanchorUs: Int64 = 50_000

    private(set) var samples: [LabClockSample] = []
    private var reported: Int64?
    private var reportedAtHostUs: UInt64 = 0

    var isEmpty: Bool { samples.isEmpty }
    var count: Int { samples.count }

    /// The exchange with the least round trip of the window.
    var best: LabClockSample? { samples.min { $0.rttUs < $1.rttUs } }

    /// `nowHostUs`: the host clock when the sample was taken (it paces the creep).
    mutating func add(_ s: LabClockSample, nowHostUs: UInt64) {
        if samples.count == Self.capacity { samples.removeFirst() }
        samples.append(s)
        guard let target = best?.offsetUs else { return }
        guard let current = reported else {
            reported = target; reportedAtHostUs = nowHostUs
            return
        }
        let elapsed = nowHostUs > reportedAtHostUs ? Double(nowHostUs - reportedAtHostUs) : 0
        let limit = Int64((elapsed * Self.creepPerSecond / 1.0).rounded(.up))
        let diff = target - current
        if abs(diff) > Self.reanchorUs { reported = target }
        else { reported = current + max(-limit, min(limit, diff)) }
        reportedAtHostUs = nowHostUs
    }

    /// Agent clock minus host clock, nil before the first exchange.
    var offsetUs: Int64? { reported }

    /// A stamp on the agent's clock as host microseconds; nil before the first exchange.
    func hostUs(forAgentUs agentUs: UInt64) -> Int64? {
        reported.map { Int64(agentUs) - $0 }
    }

    /// The same as host seconds on `LabTakeClock.hostNow()`'s clock.
    func hostSeconds(forAgentUs agentUs: UInt64) -> Double? {
        hostUs(forAgentUs: agentUs).map { Double($0) / 1_000_000 }
    }

    mutating func reset() { samples = []; reported = nil; reportedAtHostUs = 0 }
}

/// Hands out ping ids and remembers when each left, so a pong becomes a sample.
struct LabPingTracker {
    private var next: UInt64 = 0
    private var pending: [(id: UInt64, t1: UInt64)] = []

    mutating func nextPing(nowHostUs: UInt64) -> (id: UInt64, t1: UInt64) {
        next += 1
        pending.append((next, nowHostUs))
        if pending.count > 32 { pending.removeFirst(pending.count - 32) }
        return (next, nowHostUs)
    }

    /// The pong for `id` arrived at `t4`. Nil for an id never sent or already answered.
    mutating func pong(id: UInt64, t2: UInt64, t3: UInt64, t4: UInt64) -> LabClockSample? {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return nil }
        let t1 = pending.remove(at: i).t1
        return LabClockSample.exchange(t1: t1, t2: t2, t3: t3, t4: t4)
    }
}

enum LabClockRules {
    /// PROTOCOL.md section 4: at least one ping a second.
    static let pingInterval: TimeInterval = 1
    /// Pings sent in quick succession when a link opens, so there is an estimate before the first picture.
    static let warmupPings = 5
    static let warmupInterval: TimeInterval = 0.15

    static func hostMicros(_ hostSeconds: Double) -> UInt64 { hostSeconds <= 0 ? 0 : UInt64((hostSeconds * 1_000_000).rounded()) }
}
