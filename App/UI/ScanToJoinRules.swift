//
//  ScanToJoinRules.swift
//
//  The words and the one decision behind every "scan to join" sheet (`ScanToJoinSheet`): what the live status row
//  says. Pure values, so a test can hold the wording (Tests/ScanToJoinRulesTests.swift).
//

import Foundation

/// The live status row of a scan-to-join sheet.
enum ScanStatus: Equatable {
    case waiting(String)
    case connected(name: String)
    case problem(String)

    var text: String {
        switch self {
        case .waiting(let line), .problem(let line): return line
        case .connected(let name): return "\(name) connected"
        }
    }
}

enum ScanToJoinRules {
    static let addPhoneTitle = "Add a phone camera"
    static let phoneWaiting = "Waiting for a phone\u{2026}"
    static let phoneStopped = "Phone stopped sending"
    static let phoneHelpScan = "Open your phone\u{2019}s camera and scan. Use the same Wi-Fi as this Mac."
    static let phoneHelpWarning = "First time only: tap Show Details, then visit this website."
    static let phoneFootnote = "One phone at a time."
    static let copyLink = "Copy link"
    static let copiedLink = "Copied"
    static let newCode = "New code"
    static let done = "Done"

    static let coHostTitle = "Invite a co-host"
    static let coHostWaiting = "Waiting for someone to scan\u{2026}"

    /// What the phone sheet's status row shows. A problem (the server could not start, the firewall) wins; a phone that is
    /// sending is "<name> connected"; one that came and went says it stopped; otherwise we are waiting.
    static func phoneStatus(problem: String?, firewallLine: String?, phoneName: String?, sending: Bool, everConnected: Bool) -> ScanStatus {
        if let problem { return .problem(problem) }
        if let firewallLine { return .problem(firewallLine) }
        if sending {
            let name = (phoneName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return .connected(name: name.isEmpty ? "Phone" : name)
        }
        return .waiting(everConnected ? phoneStopped : phoneWaiting)
    }
}
