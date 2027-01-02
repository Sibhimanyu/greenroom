//
//  LabLivenessRules.swift
//
//  Is the machine still there? A tester Mac whose Wi-Fi goes off sends no FIN, so the link looks open for a very long time.
//  The host pings every second (`LabClockRules.pingInterval`) and the agent answers each with `clock.pong`, so any inbound
//  message or media frame is proof of life. After 5 s of nothing the machine is "Not responding"; after 15 s the link is torn
//  down and the normal reconnecting path takes over. Pure values; tested in Lab/Tests/LabLivenessRulesTests.swift.
//
import Foundation

enum LabLivenessRules {
    static let quietAfter: TimeInterval = 5
    static let dropAfter: TimeInterval = 15
    static let checkInterval: TimeInterval = 0.5
    /// A check this late means this Mac stalled or slept, so the silence says nothing about the device.
    static let stallAfter: TimeInterval = 2

    enum State: Equatable { case alive, notResponding, dead }

    static func state(silence: TimeInterval) -> State {
        silence >= dropAfter ? .dead : silence >= quietAfter ? .notResponding : .alive
    }

    static func stalled(sinceLastCheck: TimeInterval) -> Bool { sinceLastCheck >= stallAfter }

    /// Whole seconds of silence, for the counting label.
    static func seconds(since lastHeard: Double, now: Double) -> Int { Int(max(0, now - lastHeard)) }

    /// `linked`: the connection is still up. Once it is torn down the same count goes on as "Reconnecting".
    static func label(seconds: Int, linked: Bool) -> String {
        "\(linked ? "Not responding" : "Reconnecting") \u{00B7} \(seconds) s"
    }

    /// A laptop that is not heard from, in the words of Lab's pages (server/lab/API-live.md).
    static func lost(_ name: String, since: Date, calendar: Calendar = .current) -> String {
        "\(name) has not been heard since \(LabLaptopsRules.clock(since.timeIntervalSince1970 * 1000, calendar))"
    }

    static let lostCheck = "Check that it is awake and has internet."
}

/// Control input for a machine that is not answering is dropped, not queued: queued clicks and keys would all arrive at
/// once when the link recovers, long after the observer made them. The one exception is letting go of a key or a button
/// whose press already went out, so nothing stays held down on the tester's Mac.
struct LabInputGate {
    private var keys = Set<String>()
    private var buttons = Set<HostMouseButton>()

    /// True: send it.
    mutating func admit(_ input: LabControlInput, quiet: Bool) -> Bool {
        switch input {
        case .move, .scroll: return !quiet
        case let .key(name, down, _):
            guard down else { let held = keys.remove(name) != nil; return !quiet || held }
            guard !quiet else { return false }
            keys.insert(name)
            return true
        case let .button(_, _, button, action):
            switch action {
            case .up: let held = buttons.remove(button) != nil; return !quiet || held
            case .down: guard !quiet else { return false }; buttons.insert(button); return true
            case .click: return !quiet
            }
        }
    }

    mutating func reset() { keys = []; buttons = [] }
}
