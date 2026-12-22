//
//  LabDigitBoxRules.swift
//
//  The six digit boxes of the Pair sheet (docs/specs/lab-ux.md, "Pairing"). One hidden text field takes everything typed
//  or pasted and the boxes only draw it, so the rules are small: what the field keeps (digits, at most six), which box is
//  next to fill, whether the last digit just went in (that submits: there is no Pair button), and the 3 + 3 grouping.
//  Typing moves along, a paste fills every box it has digits for, Delete takes the last digit off and so moves back.
//  Pure: Foundation only; tested in Lab/Tests/LabDigitBoxRulesTests.swift.
//
import Foundation

enum LabDigitBoxRules {
    static let count = LabPairingRules.codeLength
    /// 3 + 3: a gap goes before the box with this index.
    static let gapBefore = 3

    struct State: Equatable {
        /// What the boxes hold: digits only, at most six.
        var digits: String
        /// The box that takes the next digit (0 to 5); the last box while all six are filled.
        var active: Int
        /// The sixth digit has just gone in: the sheet submits.
        var submits: Bool
    }

    /// The state after the field's text changed from `previous` to `typed`.
    static func apply(typed: String, previous: String = "") -> State {
        let digits = LabPairingRules.sanitized(typed)
        let before = LabPairingRules.sanitized(previous)
        return State(digits: digits, active: min(digits.count, count - 1),
                     submits: digits.count == count && before.count < count)
    }

    /// One string per box: the digit, or "" for an empty one.
    static func slots(_ digits: String) -> [String] {
        let clean = LabPairingRules.sanitized(digits).map(String.init)
        return (0..<count).map { $0 < clean.count ? clean[$0] : "" }
    }

    /// Whether the gap between the two groups sits before box `index`.
    static func hasGap(before index: Int) -> Bool { index == gapBefore }

    /// What VoiceOver reads for the whole entry: "3 of 6 digits: 4, 8, 2".
    static func spoken(_ digits: String) -> String {
        let clean = LabPairingRules.sanitized(digits)
        if clean.isEmpty { return "No digits typed yet, 6 needed" }
        return "\(clean.count) of \(count) digits: " + clean.map(String.init).joined(separator: ", ")
    }
}

/// The one line under the boxes (it changes: counting down, wrong code, closed) and the clock in it.
enum LabPairLineRules {
    enum Tone: Equatable { case normal, amber }

    struct Line: Equatable {
        var text: String
        var tone: Tone
    }

    /// "4:52" for the seconds left in the device's window.
    static func countdown(secondsLeft: Int) -> String {
        let s = max(0, secondsLeft)
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    /// Why the device's window is shut.
    enum ClosedReason: Equatable { case triesUsedUp, expired }

    /// The line for the sheet's state. `message` is the verdict's sentence after a wrong code (amber); `closed` is the
    /// device's window being shut (three wrong tries, timed out) and wins over everything.
    static func line(deviceName: String, secondsLeft: Int?, message: String?, closed: ClosedReason?) -> Line {
        switch closed {
        case .triesUsedUp: return Line(text: "Pairing closed after 3 tries. Press Pair to start again.", tone: .amber)
        case .expired: return Line(text: "That code has expired. Press Pair to start again.", tone: .amber)
        case nil: break
        }
        if let message { return Line(text: message, tone: .amber) }
        if let secondsLeft {
            if secondsLeft <= 0 { return Line(text: "That code has expired. Press Pair to start again.", tone: .amber) }
            return Line(text: "The code is on \(deviceName)\u{2019}s screen for \(countdown(secondsLeft: secondsLeft))", tone: .normal)
        }
        return Line(text: "The code is on \(deviceName)\u{2019}s screen.", tone: .normal)
    }

    /// The sheet's title: what to look at.
    static func title(deviceName: String, onScreen: Bool) -> String {
        onScreen ? "Type the code shown on \(deviceName)" : "Type the code from \(deviceName)"
    }

    /// The no-display fallback paragraph (before the command).
    static func noDisplayWords(deviceName: String) -> String {
        "Nobody is signed in on \(deviceName), so it can\u{2019}t show a code. On that laptop, run the command below and type the code it prints."
    }

    static let noDisplayCommand = "sudo grlab pair"

    /// "Paired with Ana's MacBook".
    static func successWords(deviceName: String) -> String { "Paired with \(deviceName)" }
}
