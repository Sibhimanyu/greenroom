//
//  LabPairingRules.swift
//
//  The code a person types into the Pair sheet (docs/specs/lab.md R9 to R11).
//  Pressing Pair on a found device asks it to show a 6-digit code on its own
//  screen (`pair.request`); the agent holds a 5-minute window open and three
//  wrong tries close it. The agent counts the tries and the time; the host only
//  has the typing, the verdicts, the words, and the sheet's stage (`Stage`):
//  asking, typing the code, or stopped. The exchange itself (SPAKE2, certificate
//  fingerprints) is `LabPairingClient`. Pure: Foundation only.
//
import Foundation

enum LabPairingRules {
    static let codeLength = 6

    /// What the field keeps of whatever was typed or pasted: digits only, at most six.
    /// "123 456" and "123-456" both become "123456".
    static func sanitized(_ typed: String) -> String {
        String(typed.filter { $0.isASCII && $0.isNumber }.prefix(codeLength))
    }

    static func isComplete(_ typed: String) -> Bool { sanitized(typed).count == codeLength }

    /// The same code shown the way it is read aloud: "123 456".
    static func display(_ code: String) -> String {
        let digits = sanitized(code)
        guard digits.count > 3 else { return digits }
        return digits.prefix(3) + " " + digits.dropFirst(3)
    }

    enum Verdict: Equatable {
        case paired
        /// `triesLeft` is how many more wrong codes the window takes.
        case wrong(triesLeft: Int)
        /// Three wrong tries: the device closed its window; run the pair command again.
        case windowClosed
        /// More than 5 minutes passed.
        case windowExpired
        /// Another pairing attempt is running on the device.
        case busy
        /// The exchange failed in some other way; the sentence says how.
        case failed(String)
    }

    /// The sentence under the field for a verdict (nil when paired: the sheet closes).
    static func message(for verdict: Verdict) -> String? {
        switch verdict {
        case .paired: return nil
        case .wrong(let left):
            return left == 1 ? "That code did not match. One try left." : "That code did not match. \(left) tries left."
        case .windowClosed: return "Too many wrong codes. The device closed pairing: press Pair for it again to get a new code."
        case .windowExpired: return "That code has expired. Press Pair for the device again to get a new one."
        case .busy: return "The device is busy with another pairing attempt. Try again in a moment."
        case .failed(let why): return why
        }
    }

    /// Why the Pair button is dimmed, or nil when it may run (the same function answers both, DESIGN.md).
    static func pairBlockReason(typed: String, closed: Bool) -> String? {
        if closed { return "Pairing is closed. Press Pair for the device again to get a new code." }
        if !isComplete(typed) { return "Type the 6-digit code the device shows." }
        return nil
    }

    // MARK: Asking the device to show a code

    /// The agent's answer to `pair.request` (PROTOCOL.md: `pair.waiting`, or `pair.failed` with a reason), or why there was none.
    enum RequestOutcome: Equatable {
        /// A code is on the device's screen; the window is open for this many seconds.
        case waiting(expiresIn: Int)
        /// Nobody is signed in on the device, or its helper is not running: it cannot show a code.
        case noDisplay
        /// It is already showing a code for another Mac.
        case busy
        case rateLimited
        /// Could not ask (unreachable, timed out, an unknown reason); the sentence says how.
        case failed(String)
    }

    /// Where the Pair sheet is.
    enum Stage: Equatable {
        /// The request is on its way.
        case asking
        /// Typing the code. `onScreen`: the device shows it (`pair.waiting`), and the device must be told if the sheet closes
        /// unpaired. Not `onScreen`: the person reads it from `sudo grlab pair` (`no_display`), and there is nothing to cancel.
        case typing(onScreen: Bool)
        /// Nothing to type: the sentence says why and what to do.
        case stopped(String)
    }

    static func stage(for outcome: RequestOutcome) -> Stage {
        switch outcome {
        case .waiting: return .typing(onScreen: true)
        case .noDisplay: return .typing(onScreen: false)
        case .busy: return .stopped(busyWords)
        case .rateLimited: return .stopped(rateLimitedWords)
        case .failed(let why): return .stopped(why)
        }
    }

    static let noDisplayWords = "This device cannot show a code on its screen (no one is signed in, or the helper is not running). On the device run: sudo grlab pair \u{2014} then type that code here."
    static let busyWords = "That device is already showing a code for another Mac. Try again in a moment."
    static let rateLimitedWords = "Asked too often. Wait a few seconds and try again."

    /// The line above the field.
    static func prompt(_ stage: Stage, deviceName: String) -> String {
        switch stage {
        case .asking: return "Asking \(deviceName) to show a code\u{2026}"
        case .typing(let onScreen): return onScreen ? "Type the code shown on \(deviceName)\u{2019}s screen" : noDisplayWords
        case .stopped(let why): return why
        }
    }

    /// The device has to be told to close its window when the sheet goes away only if it accepted the request and no pairing happened.
    static func shouldCancel(stage: Stage, paired: Bool) -> Bool {
        if paired { return false }
        if case .typing(onScreen: true) = stage { return true }
        return false
    }
}
