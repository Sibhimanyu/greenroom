//
//  HelperPairingCardRules.swift
//
//  The pairing card: what the tester sees when the control room asks to pair (PROTOCOL.md sections 5 and 9). The service
//  sends `pairing.show {code, host_name, expires_at}`, then `pairing.update` as the window goes (a wrong code, paired,
//  closed). These are the pure parts: the words, how the code is grouped, the countdown and its ring, and how each update
//  changes the card. `HelperCardViews` draws it on the shared card (HelperCardRules).
//
//  The code is the hero, read aloud from a chair: mono, 72 pt semibold, 3 + 3 digits with a wide gap, primary colour. Never coloured, never dots.
//
import CoreGraphics
import Foundation

enum PairingPhase: Equatable { case waiting, paired, closed }

struct PairingCard: Equatable {
    var code: String
    var hostName: String
    var expiresAt: Date
    /// How long the window is open in all (the countdown ring's full circle).
    var windowSeconds = PairingCardRules.windowSeconds
    var phase = PairingPhase.waiting
    /// After a wrong code: the tries that remain. Nil until one happens.
    var triesLeft: Int?
    /// Counts the wrong codes. The card shakes once each time it goes up.
    var shakes = 0
}

enum PairingCardRules {
    static let maxHostNameLength = 60
    static let windowSeconds = 300
    /// How long "Paired with ..." and "Pairing closed" stay before the card leaves (long enough to read both lines).
    static let pairedLinger: TimeInterval = 2
    static let closedLinger: TimeInterval = 3
    static let codeFontSize: CGFloat = 72
    /// The gap between the two groups of three.
    static let groupGap: CGFloat = 28

    /// The host's name as shown: control characters out, trimmed, at most 60 characters.
    static func cleanHostName(_ raw: String) -> String { CardRules.clean(raw, limit: maxHostNameLength) }

    static let title = "Your observer wants to pair"

    /// Under the title: what to do, and which Mac asked (so an unexpected request can be told apart).
    static func instruction(hostName: String) -> String {
        let name = cleanHostName(hostName)
        return name.isEmpty ? "Tell them this code." : "Tell them this code to pair with \(name)."
    }

    static func pairedLine(hostName: String) -> String {
        let name = cleanHostName(hostName)
        return name.isEmpty ? "Paired" : "Paired with \(name)"
    }

    static let pairedNote = "You\u{2019}re all set."
    static let closedLine = "Pairing closed"
    static let closedNote = "Your observer can start again."
    static let hint = "Not expecting this? Do nothing."

    /// "That didn't match. Read it again. 2 tries left."
    static func wrongCodeLine(triesLeft: Int) -> String {
        "That didn't match. Read it again. \(triesLeft) \(triesLeft == 1 ? "try" : "tries") left."
    }

    /// Six digits are shown as two groups of three; anything else is shown as it is (one group, nil second).
    static func codeGroups(_ code: String) -> (String, String?) {
        guard code.count == 6, code.allSatisfy(\.isASCII), code.allSatisfy(\.isNumber) else { return (code, nil) }
        return (String(code.prefix(3)), String(code.suffix(3)))
    }

    /// "123 456", for the accessibility label and the selftest.
    static func groupedCode(_ code: String) -> String {
        let (a, b) = codeGroups(code)
        return b.map { "\(a) \($0)" } ?? a
    }

    static func secondsLeft(expiresAt: Date, now: Date) -> Int {
        max(0, Int(expiresAt.timeIntervalSince(now).rounded(.up)))
    }

    /// "4:52".
    static func countdown(secondsLeft: Int) -> String {
        let s = max(0, secondsLeft)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// The part of the ring still full, 0 to 1.
    static func ringFraction(secondsLeft: Int, windowSeconds: Int) -> Double {
        guard windowSeconds > 0 else { return 0 }
        return min(1, max(0, Double(secondsLeft) / Double(windowSeconds)))
    }

    static func isExpired(_ card: PairingCard, now: Date) -> Bool { secondsLeft(expiresAt: card.expiresAt, now: now) == 0 }

    /// How the card changes when the service says what happened to the window. A card that already ended ignores it.
    /// A wrong code with no tries left is the window closing.
    static func apply(_ state: HelperPairingState, triesLeft: Int?, to card: PairingCard) -> PairingCard {
        guard card.phase == .waiting else { return card }
        var c = card
        switch state {
        case .paired: c.phase = .paired; c.triesLeft = nil
        case .closed: c.phase = .closed; c.triesLeft = nil
        case .wrongCode:
            if let n = triesLeft, n > 0 { c.triesLeft = n; c.shakes += 1 }
            else { c.phase = .closed; c.triesLeft = nil }
        }
        return c
    }

    /// How long an ended card stays; nil while it is waiting.
    static func linger(_ phase: PairingPhase) -> TimeInterval? {
        switch phase {
        case .waiting: nil
        case .paired: pairedLinger
        case .closed: closedLinger
        }
    }
}
