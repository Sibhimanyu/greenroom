//
//  LabPairingRules.swift
//
//  The code a person types into "Pair a device" (docs/specs/lab.md R9 to R11).
//  An agent prints a 6-digit code and holds a 5-minute window open; three wrong
//  tries close it. M1 only has the typing and the verdicts; the real exchange
//  (SPAKE2, certificate fingerprints) is M3. Pure: Foundation only.
//
import Foundation

enum LabPairingRules {
    static let codeLength = 6
    static let maxWrongTries = 3
    static let windowSeconds: TimeInterval = 5 * 60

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

    /// One pairing window as the host sees it. Value type, so the sheet holds it in `@State`.
    struct Attempts: Equatable {
        private(set) var wrong = 0
        private(set) var openedAt: Date

        init(openedAt: Date = Date()) { self.openedAt = openedAt }

        var isClosed: Bool { wrong >= LabPairingRules.maxWrongTries }

        func isExpired(now: Date) -> Bool { now.timeIntervalSince(openedAt) > LabPairingRules.windowSeconds }

        /// Tries `typed` against the code the device printed.
        mutating func submit(_ typed: String, expected: String, now: Date = Date()) -> Verdict {
            if isClosed { return .windowClosed }
            if isExpired(now: now) { return .windowExpired }
            if LabPairingRules.sanitized(typed) == LabPairingRules.sanitized(expected),
               LabPairingRules.isComplete(typed) {
                return .paired
            }
            wrong += 1
            return isClosed ? .windowClosed : .wrong(triesLeft: LabPairingRules.maxWrongTries - wrong)
        }
    }

    /// The sentence under the field for a verdict (nil when paired: the sheet closes).
    static func message(for verdict: Verdict) -> String? {
        switch verdict {
        case .paired: return nil
        case .wrong(let left):
            return left == 1 ? "That code did not match. One try left." : "That code did not match. \(left) tries left."
        case .windowClosed: return "Too many wrong codes. The device closed pairing: ask for a new code on the device."
        case .windowExpired: return "That code has expired. Ask for a new one on the device."
        case .busy: return "The device is busy with another pairing attempt. Try again in a moment."
        case .failed(let why): return why
        }
    }

    /// Why the Pair button is dimmed, or nil when it may run (the same function answers both, DESIGN.md).
    static func pairBlockReason(typed: String, closed: Bool) -> String? {
        if closed { return "Pairing is closed. Ask for a new code on the device." }
        if !isComplete(typed) { return "Type the 6-digit code the device shows." }
        return nil
    }
}
