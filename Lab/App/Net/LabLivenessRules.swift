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
}
