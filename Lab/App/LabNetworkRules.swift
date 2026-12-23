//
//  LabNetworkRules.swift
//
//  The observer and a tester machine's Wi-Fi (Lab/Agent/PROTOCOL.md 6.22): what the machine reports, what can be asked of
//  it, and the words for both. Only network names travel, never a password. Foundation only; tested in
//  Lab/Tests/LabNetworkRulesTests.swift.
//
import Foundation

/// `device.network`: the machine's Wi-Fi now.
struct LabNetworkReport: Equatable {
    /// The network it is on, when the machine can say.
    var ssid: String?
    /// The saved networks it can be switched to.
    var saved: [String] = []
    var locked = false
    /// Seconds since 1970 until which the tester may change the Wi-Fi.
    var allowedUntil: Int?
    var labSSID: String?
}

enum LabNetworkRequest: Equatable {
    /// Let the tester change the Wi-Fi for this many minutes.
    case allow(minutes: Int)
    case lockNow
    case switchTo(String)
}

enum LabNetworkRules {
    static let capability = "network.control"
    static let allowMinutes = 10
    static let allowTitle = "Let the tester change Wi-Fi (\(allowMinutes) min)"
    static let lockNowTitle = "Lock now"

    /// The tester may change the Wi-Fi at this moment.
    static func isAllowed(_ report: LabNetworkReport, now: Date) -> Bool {
        report.allowedUntil.map { Double($0) > now.timeIntervalSince1970 } ?? false
    }

    static func current(_ report: LabNetworkReport) -> String { report.ssid ?? "Not known" }

    static func lockLine(_ report: LabNetworkReport, now: Date, time: (Date) -> String = clock) -> String {
        if isAllowed(report, now: now), let until = report.allowedUntil {
            return "Tester can change Wi-Fi until \(time(Date(timeIntervalSince1970: Double(until))))"
        }
        if report.locked, let lab = report.labSSID { return "Locked to \(lab)" }
        return "Not locked"
    }

    static func lockSymbol(_ report: LabNetworkReport, now: Date) -> String {
        report.locked && !isAllowed(report, now: now) ? "lock.fill" : "lock.open"
    }

    private static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// Allow while locked, Lock now while allowed, neither on a machine whose lab turned the lock off.
    static func lockRequest(_ report: LabNetworkReport, now: Date) -> (title: String, request: LabNetworkRequest)? {
        if isAllowed(report, now: now) { return (lockNowTitle, .lockNow) }
        return report.locked ? (allowTitle, .allow(minutes: allowMinutes)) : nil
    }

    /// The saved networks other than the one it is on.
    static func choices(_ report: LabNetworkReport) -> [String] {
        report.saved.filter { $0 != report.ssid }
    }

    static func switchTitle(machine: String, ssid: String) -> String { "Switch \(machine) to \(ssid)?" }
    static let switchMessage = "It comes back by itself if it can\u{2019}t reach this Mac."
    static let switchButton = "Switch"

    /// The toast while the machine moves.
    static func switching(machine: String, ssid: String) -> String { "\(machine): switching to \(ssid)\u{2026}" }

    // MARK: The take's log

    static func logAllowed(machine: String, minutes: String) -> String { "\(machine): tester may change Wi-Fi for \(minutes) min" }
    static func logLocked(machine: String) -> String { "\(machine): Wi-Fi locked again" }
    static func logSwitch(machine: String, ssid: String) -> String { "\(machine): asked to switch Wi-Fi to \(ssid)" }
}
