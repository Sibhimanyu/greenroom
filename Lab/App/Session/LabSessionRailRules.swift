//
//  LabSessionRailRules.swift
//
//  One layout for a session (docs/specs/lab-crew.md CR44): what the narrow column says about each laptop, and the only
//  things said beside the shown one's name, which are what is wrong. Pure; tested in Lab/Tests/LabSessionRailRulesTests.swift.
//
import Foundation

enum LabSessionDot: Equatable { case ready, recording, lost, waiting }

enum LabSessionRailRules {
    static func state(connected: Bool, wasConnected: Bool, silent: Bool, recorded: Bool, clock: String) -> (dot: LabSessionDot, words: String) {
        if silent || (wasConnected && !connected) { return (.lost, "Lost") }
        if !connected { return (.waiting, "Connecting") }
        return recorded ? (.recording, clock) : (.ready, "")
    }

    /// The control chip. This Mac has none.
    static func control(inControl: Bool, pending: Bool, other: String?) -> String {
        if inControl { return "You are in control" }
        if pending { return "Asking for control\u{2026}" }
        if let other, !other.isEmpty { return "\(other) has control" }
        return "No one has control"
    }

    /// "Camera is not ready", one for each permission the laptop lacks. Input Monitoring has its own line while it matters.
    static func notReady(_ missing: [String], inputSaid: Bool, inputName: String) -> [(name: String, words: String)] {
        missing.filter { !(inputSaid && $0 == inputName) }.map { ($0, "\($0) is not ready") }
    }

    /// Said only when the session has a website and it is not open there.
    static func website(wanted: Bool, open: Bool, line: String?) -> String? {
        guard wanted, !open else { return nil }
        return line ?? "Test website is not open"
    }
}
