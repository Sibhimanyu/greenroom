//
//  LabClock.swift
//
//  The host take clock (docs/specs/lab.md R26): every track (layers, voices, events, notes, clicks) is stamped on
//  the host's clock and moved by the take's pauses with Greenroom's own `PauseClock`, so a pause drops samples in
//  every file at once and a moment has the same time in all of them. Tested with a fake clock.
//
import CoreMedia
import Foundation

final class LabTakeClock {
    private let pauses = PauseClock()
    private let lock = NSLock()
    private var _start: Double?

    /// Host-clock seconds now (the same clock the capture stamps use).
    static func hostNow() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    /// Host time the take began; nil before it has.
    var start: Double? { lock.lock(); defer { lock.unlock() }; return _start }

    func begin(at host: Double) {
        pauses.reset()
        lock.lock(); _start = host; lock.unlock()
    }

    func end() { lock.lock(); _start = nil; lock.unlock() }

    var isPaused: Bool { pauses.isPaused }

    @discardableResult func pause(at host: Double) -> Bool { pauses.pause(at: host) }
    @discardableResult func resume(at host: Double) -> Bool { pauses.resume(at: host) }

    /// A host time moved back by the pauses before it, or nil inside a pause or before the take began: what the writers take.
    func mapped(_ host: Double) -> Double? {
        guard let start = start, host >= start else { return nil }
        return pauses.offset(at: host).map { host - $0 }
    }

    /// Seconds into the take (the file time), nil inside a pause or before the start.
    func seconds(at host: Double) -> Double? {
        guard let start, let mapped = mapped(host) else { return nil }
        return mapped - start
    }

    /// Where the take is at `host`: holds the moment a pause began while paused. Always a number during a take.
    func position(at host: Double) -> Double {
        guard let start else { return 0 }
        return pauses.position(at: host, firstFrame: start)
    }

    /// Milliseconds for an event stamped now: the position (an event during a pause lands where the pause began).
    func ms(at host: Double) -> Int { Int((position(at: host) * 1000).rounded()) }
}
