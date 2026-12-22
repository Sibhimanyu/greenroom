//
//  HelperResumeRules.swift
//
//  Starting a capture again after it stopped by itself (PROTOCOL.md 6.20): the tester pressed "Stop Sharing" in the
//  menu bar, ScreenCaptureKit or AVFoundation gave an error, or another app took the camera for a while. Pure
//  Foundation: the controller owns the timers, this says when. The system's own sharing indicator is left alone.
//
import Foundation

/// Why a source stopped or paused by itself.
enum CaptureInterruption: Equatable {
    /// The person at the Mac stopped the sharing. Resumed only when the lab's policy says so.
    case userStopped
    /// An error: the source is gone and a new one is needed.
    case failed
    /// Paused by the system (another app has the device). The source stays; `interruptionEnded` follows.
    case interrupted
    case interruptionEnded

    /// `code` of the `device.lost` this causes.
    var code: String {
        switch self {
        case .userStopped: "user_stopped"
        case .failed: "failed"
        case .interrupted, .interruptionEnded: "interrupted"
        }
    }
}

/// A source that can say it stopped or paused by itself.
protocol InterruptibleSource: AnyObject {
    /// Set before `start`. Called on any thread; `why` is the sentence a person reads.
    var onInterrupt: ((CaptureInterruption, String) -> Void)? { get set }
}

struct ResumeRules: Equatable {
    /// Waits before each attempt in turn; the last one repeats.
    var delays: [TimeInterval] = [1, 2, 5, 10]
    /// At most this many attempts in any `window`.
    var maxPerWindow = 6
    var window: TimeInterval = 60
    /// A stream that ran this long before stopping again starts over at the first wait (the cap still counts).
    var stableSeconds: TimeInterval = 30
}

/// One device's attempts.
struct ResumeState: Equatable {
    private(set) var step = 0
    /// When the recent attempts fire.
    private(set) var attempts: [TimeInterval] = []
    private var runningSince: TimeInterval?

    /// It is running.
    mutating func running(now: TimeInterval) { runningSince = now }

    /// Seconds to wait before the next attempt, which this counts.
    mutating func nextDelay(now: TimeInterval, rules: ResumeRules) -> TimeInterval {
        if let since = runningSince, now - since >= rules.stableSeconds { step = 0 }
        runningSince = nil
        let base = rules.delays.isEmpty ? 1 : rules.delays[min(step, rules.delays.count - 1)]
        step += 1
        var fire = now + base
        attempts.removeAll { $0 <= now - rules.window }
        let cap = max(1, rules.maxPerWindow)
        if attempts.count >= cap { fire = max(fire, attempts[attempts.count - cap] + rules.window) }
        attempts.append(fire)
        return fire - now
    }
}
