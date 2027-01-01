//
//  SharedSoundReport.swift
//  Greenroom Rooms
//
//  What happens to the sound of a shared screen, in numbers: how much the capture gave and how much of it the call
//  took. One line in the log every half minute and at each change, and a fault when sound was captured for a while
//  and none of it reached the call. Also the line naming the apps a screen capture lists. Numbers and bundle ids only.
//  Foundation only; the tests compile this file as it is.
//

import Foundation

/// Counts blocks of the shared sound at both ends. Any thread.
final class SharedSoundMeter {
    struct Count: Equatable {
        var blocks = 0
        var peak: Float = 0

        mutating func add(_ other: Count) { blocks += other.blocks; peak = max(peak, other.peak) }
    }

    struct Window: Equatable {
        var captured = Count()
        var handed = Count()
    }

    private let lock = NSLock()
    private var window = Window()

    /// One block from the screen capture.
    func captured(_ samples: [Float]) { count(samples, into: \.captured) }
    /// The shared sound inside one block the call took. A block with none of it is not counted.
    func handed(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        count(samples, into: \.handed)
    }

    private func count(_ samples: [Float], into end: WritableKeyPath<Window, Count>) {
        var peak: Float = 0
        for v in samples { let a = abs(v); if a > peak { peak = a } }
        lock.lock(); defer { lock.unlock() }
        window[keyPath: end].add(Count(blocks: 1, peak: peak))
    }

    /// What was counted since the last take.
    func take() -> Window {
        lock.lock(); defer { window = Window(); lock.unlock() }
        return window
    }
}

/// Looked at about twice a second while a room is open.
struct SharedSoundReport: Equatable {
    /// A line at least this often while sharing.
    static let every: TimeInterval = 30
    /// Sound captured this long with none of it reaching the call is a fault.
    static let stuckAfter: TimeInterval = 10
    /// A pause shorter than this is still "sound": for the fault, and (longer) for what counts as a change.
    static let gap: TimeInterval = 3
    static let settled: TimeInterval = 5
    /// Faults acted on in one share; after these the room only says it.
    static let limit = 3
    /// Under this (about -60 dB) is silence.
    static let audible: Float = 0.001

    struct Facts: Equatable {
        /// A screen, app or window is shared: something is meant to be captured.
        var sharing = false
        /// The call should be taking it now: on the call's sound, the microphone is its way, and not muted in the call.
        var expected = false
        var voiceHeld = false
        var originalSound = false
    }

    struct Answer: Equatable {
        var line: String?
        /// Make the way to the call again.
        var retry = false
    }

    private struct State: Equatable {
        var captured, heard, handed, handedHeard, voiceHeld, originalSound: Bool
    }

    /// Captured and not reaching the call.
    private(set) var stuck = false
    private(set) var faults = 0
    var spent: Bool { stuck && faults >= Self.limit }

    private var since: TimeInterval?
    private var total = SharedSoundMeter.Window()
    private var state: State?
    private var capturedAt, heardAt, handedAt, handedHeardAt: TimeInterval?
    private var stuckSince: TimeInterval?

    /// The share or the way changed, or "Try again": the tries are whole again.
    mutating func startOver() { stuck = false; faults = 0; stuckSince = nil }

    mutating func look(_ window: SharedSoundMeter.Window, _ facts: Facts, now: TimeInterval) -> Answer {
        guard facts.sharing else { self = SharedSoundReport(); return Answer() }
        // The first look's count is from before the line's time starts.
        if since != nil {
            total.captured.add(window.captured)
            total.handed.add(window.handed)
        }
        if window.captured.blocks > 0 { capturedAt = now }
        if window.captured.peak > Self.audible { heardAt = now }
        if window.handed.blocks > 0 { handedAt = now }
        if window.handed.peak > Self.audible { handedHeardAt = now }
        func within(_ at: TimeInterval?, _ span: TimeInterval) -> Bool { at.map { now - $0 < span } ?? false }

        var answer = Answer()
        let current = State(captured: within(capturedAt, Self.settled), heard: within(heardAt, Self.settled),
                            handed: within(handedAt, Self.settled), handedHeard: within(handedHeardAt, Self.settled),
                            voiceHeld: facts.voiceHeld, originalSound: facts.originalSound)
        let start = since ?? now
        since = start
        if let old = state, old != current || now - start >= Self.every {
            answer.line = Self.line(total, over: now - start, facts)
            total = SharedSoundMeter.Window()
            since = now
        }
        state = current

        if !facts.expected || within(handedHeardAt, Self.gap) {
            stuck = false
            stuckSince = nil
        } else if within(heardAt, Self.gap) {
            let from = stuckSince ?? now
            stuckSince = from
            if now - from >= Self.stuckAfter {
                stuck = true
                stuckSince = now
                if faults < Self.limit { faults += 1; answer.retry = true }
            }
        } else {
            stuckSince = nil   // nothing to hear just now: what was said stands
        }
        return answer
    }

    static func line(_ window: SharedSoundMeter.Window, over span: TimeInterval, _ facts: Facts) -> String {
        func end(_ c: SharedSoundMeter.Count) -> String {
            let rate = Int((Double(c.blocks) / max(span, 0.5)).rounded())
            let level = c.peak > audible ? "\(Int((20 * log10(Double(c.peak))).rounded())) dB" : "silent"
            return "\(rate) blocks a second, loudest \(c.blocks == 0 ? "none" : level)"
        }
        return "Shared sound: captured \(end(window.captured)); handed to the call \(end(window.handed)); "
            + "voice held \(facts.voiceHeld ? "yes" : "no"); original sound \(facts.originalSound ? "on" : "off")."
    }
}

/// The apps a screen capture was given, and the ones its filter leaves out. The shared sound follows the same list.
enum CaptureAppsLine {
    static func line(listed: [String], leftOut: [String]) -> String {
        func named(_ ids: [String]) -> String {
            let sorted = Set(ids.map { $0.isEmpty ? "(no id)" : $0 }).sorted()
            return sorted.isEmpty ? "0" : "\(sorted.count) (\(sorted.joined(separator: ", ")))"
        }
        return "The capture lists \(named(listed)); left out: \(named(leftOut))."
    }
}
