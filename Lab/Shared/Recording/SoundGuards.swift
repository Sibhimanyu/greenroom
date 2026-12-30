//
//  SoundGuards.swift
//  Greenroom
//
//  The small rules that keep bad sound input from trapping or growing the recorder (studio-recording R104):
//  a stamp that is NaN or absurd, a double that would trap `Int(...)`, a backlog that only grows when the writer
//  stalls. One rule each, used by the mixer, the voice files, the pause clock and the recorder's hand-offs.
//  Foundation only; the tests compile this file as it is.
//

import Foundation

enum SoundGuards {
    /// Host seconds from boot: anything outside 0...1e9 (about 31 years) is a broken stamp, not a time.
    static func isSaneTime(_ seconds: Double) -> Bool { seconds.isFinite && seconds >= 0 && seconds <= 1e9 }

    /// `Int(x)` that never traps: NaN is 0, and an enormous or infinite value is clamped to +-2^52 (far beyond any real frame count,
    /// and small enough that adding or doubling two of them cannot overflow).
    static func clampedInt(_ x: Double) -> Int {
        guard !x.isNaN else { return 0 }
        let limit = 4_503_599_627_370_496.0
        return Int(min(max(x, -limit), limit))
    }

    /// A sample that is NaN or infinite is silence (it would poison every sum it joins).
    @inline(__always) static func clean(_ sample: Float) -> Float { sample.isFinite ? sample : 0 }

    /// The most a take's voice block may be stamped ahead of where the take is: a bigger lead is a broken stamp, and the
    /// silence to fill it would be hours of encoding.
    static let maxVoiceLeadSeconds = 600.0

    /// Whether a voice block at `seconds` into the take is worth placing, given where the take is now (`position`).
    static func voiceBlockIsPlaceable(seconds: Double, position: Double) -> Bool {
        seconds.isFinite && position.isFinite && seconds <= position + maxVoiceLeadSeconds
    }
}

/// How many pieces of sound are waiting to run on a stalled queue. A producer asks `enter()` before it queues a piece;
/// a false answer means drop that piece (a gap in the sound beats a queue that grows until the app is killed).
/// The consumer calls `leave()` when the piece has run. Thread safe.
final class SoundBacklog {
    private let lock = NSLock()
    private var count = 0
    private var dropped = 0
    let limit: Int

    init(limit: Int) { self.limit = limit }

    func enter() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard count < limit else { dropped += 1; return false }
        count += 1
        return true
    }

    func leave() {
        lock.lock(); defer { lock.unlock() }
        if count > 0 { count -= 1 }
    }

    var waiting: Int { lock.lock(); defer { lock.unlock() }; return count }
    var droppedCount: Int { lock.lock(); defer { lock.unlock() }; return dropped }
}
