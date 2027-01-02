//
//  LabResumeRules.swift
//
//  The words for a tester's capture that stopped by itself and is being started again, and for a network the agent put
//  back (Lab/Agent/PROTOCOL.md 6.20, 6.21). Branches on the wire `code`, never on a `reason` sentence. Foundation only;
//  tested in Lab/Tests/LabResumeRulesTests.swift.
//
import Foundation

enum LabResumeRules {
    static let userStopped = "user_stopped"
    static let resumedCode = "resumed"
    /// The `device.notice` kinds shown and logged; both carry the agent's own sentence.
    static let networkKinds = ["network_restored", "network_switched_back", "network_switched", "network_switch_failed"]

    /// The notice while the machine is starting `source` (screen, sound, camera or mic) again.
    static func interrupted(machine: String, source: String, code: String?) -> String {
        code == userStopped ? "\(machine) stopped sharing. Resuming\u{2026}"
                            : "\(machine): \(source) interrupted. Resuming\u{2026}"
    }

    /// The notice when it is back. `stoppedCode` is the code of the stop this Mac heard of, nil if it heard none.
    static func resumed(machine: String, source: String, stoppedCode: String?) -> String {
        stoppedCode == userStopped ? "\(machine) stopped sharing. Resumed" : "\(machine): \(source) back"
    }

    /// "Lab-01: Wi-Fi was turned off. It came back after 12 s." `detail` is the agent's sentence, "what; what was done".
    static func networkRestored(machine: String, detail: String, offSeconds: Int?) -> String {
        let after = offSeconds.flatMap { $0 > 0 ? $0 : nil }
        let parts = detail.components(separatedBy: "; ")
        guard parts.count == 2 else {
            return "\(machine): \(detail.isEmpty ? "Wi-Fi restored" : detail)" + (after.map { " (\($0) s)" } ?? "")
        }
        let back = ["turned back on", "enabled again", "connected again"].contains(parts[1])
        let done = back ? "It came back" : parts[1].prefix(1).uppercased() + parts[1].dropFirst()
        return "\(machine): \(parts[0]). \(done)" + (after.map { " after \($0) s" } ?? "") + "."
    }

    // MARK: The take's log

    static func logStopped(machine: String, source: String, code: String?) -> String {
        code == userStopped ? "\(machine) stopped sharing the \(source)" : "\(machine): \(source) interrupted"
    }

    static func logResumed(machine: String, source: String) -> String { "\(machine): \(source) resumed" }
}
