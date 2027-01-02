//
//  LabSoundDelayRules.swift
//
//  Live sound without a growing delay (docs/specs/lab-crew.md CR50): how much a player of a tester's voice may have
//  waiting, how it catches up (silence is left out first, then a little of each block with a short fade), the numbers
//  written to the log, and the word about Bluetooth. Only live playing is changed: recordings keep every sample.
//  Foundation only; tested with made-up queues in Lab/Tests/LabSoundDelayRulesTests.swift.
//
import Foundation

struct LabLiveQueue: Equatable {
    /// What a player aims to have waiting, and the most it aims for on a bad network.
    static let small: Double = 60, most: Double = 120
    /// This far over the target, blocks are shortened as well.
    static let slack: Double = 40
    /// Never more than this waits: past it a block is left out.
    static let limit: Double = 240
    /// This long without running dry and the target comes down again.
    static let calm: Double = 5

    enum Act: Equatable {
        case play
        /// Silence, and enough is waiting: left out.
        case skip
        /// Too much is waiting and somebody is talking: played this much shorter.
        case trim(ms: Double)
        case drop
    }

    private(set) var target = small
    private var lastArrival: Double?
    private var lastDry: Double = 0

    /// `queuedMs` waits in the player; `drySince` is how long it has had nothing, in seconds. `now` is in seconds.
    mutating func arrive(queuedMs: Double, blockMs: Double, silent: Bool, drySince: Double = 0, now: Double) -> Act {
        // It ran dry in the middle of sound: the network is uneven, so more is kept waiting.
        if queuedMs <= 0, drySince > 0.04, let last = lastArrival, now - last < 0.5 {
            target = min(Self.most, target + 20)
            lastDry = now
        } else if target > Self.small, now - lastDry >= Self.calm {
            target -= 20
            lastDry = now
        }
        lastArrival = now
        if queuedMs >= Self.limit { return .drop }
        if queuedMs >= target, silent { return .skip }
        if queuedMs > target + Self.slack { return .trim(ms: blockMs / 4) }
        return .play
    }

    /// The block `cut` samples shorter: its end is faded in over the part before the cut, so it still ends where the
    /// next one begins.
    static func shortened(_ samples: [Float], by cut: Int) -> [Float] {
        let keep = samples.count - cut
        guard cut > 0, keep > 0 else { return samples }
        var out = Array(samples[0..<keep])
        let fade = min(cut, keep)
        for i in 0..<fade {
            let t = Float(i + 1) / Float(fade)
            out[keep - fade + i] = samples[keep - fade + i] * (1 - t) + samples[samples.count - fade + i] * t
        }
        return out
    }
}

enum LabSoundDelayRules {
    static let detailsNote = "The buffer is measured while you listen. Bluetooth headphones add 100 to 300 ms of their own."
    static let bluetoothWords = "Your headphones are Bluetooth. They add a short delay that Lab can\u{2019}t remove."

    /// One line of numbers for the log: from the laptop's microphone to here, waiting here, and this Mac's output.
    static func line(arriveMs: Double?, queueMs: Double, outputMs: Double?, skipped: Int, trimmed: Int, dropped: Int) -> String {
        func n(_ v: Double?) -> String { v.map { String(Int($0.rounded())) } ?? "?" }
        return "sound delay: arrive=\(n(arriveMs)) queue=\(n(queueMs)) output=\(n(outputMs)) ms, skipped=\(skipped) trimmed=\(trimmed) dropped=\(dropped)"
    }

    /// Mouth to ear, when every part is known.
    static func total(arriveMs: Double?, queueMs: Double, outputMs: Double?) -> Int? {
        guard let arriveMs, arriveMs >= 0 else { return nil }
        return Int((arriveMs + queueMs + (outputMs ?? 0)).rounded())
    }
}
