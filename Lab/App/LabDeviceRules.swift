//
//  LabDeviceRules.swift
//
//  Devices in Lab: what is remembered about one, which of the three words its row
//  says, and how many a session may use (docs/specs/lab.md R6 to R8, R15).
//  The words and their order are Greenroom's own (`WifiLink`, App/WifiCam/WifiDeviceRules.swift);
//  Lab does not use `WifiDeviceBook` itself because that is a ONE-live-socket machine for
//  phones and Lab holds up to four live devices at once. Pure: Foundation only.
//
import Foundation

enum LabDeviceKind: String, Codable, Equatable {
    /// The agent built into the host, so the app can be used and tested with no lab device (M1).
    case demo
    /// A labagent on another computer (M3, connected by `LabRealAgent`).
    case agent
}

/// What is remembered about a paired device (written to devices.json).
struct LabPairedDevice: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var kind: LabDeviceKind
    /// Seconds since 1970 of the pairing.
    var pairedAt: Double
    /// DEBUG only: "127.0.0.1:8770", a development agent (`labagent run --loopback`) that has no Bonjour advert. Never written by a release build.
    var address: String?

    init(id: String, name: String, kind: LabDeviceKind, pairedAt: Double, address: String? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.pairedAt = pairedAt; self.address = address
    }
}

/// What a device last said about itself (the agent's status report).
struct LabAgentStatus: Equatable {
    /// Found on the lab network right now.
    var reachable: Bool
    /// The host holds an open control link to it.
    var linked: Bool
    /// "macOS 15", "Windows 11", ... (shown in the row's detail line).
    var system: String
    /// The wired lab interface is up. A session will not start on a device without it (R25).
    var wiredUp: Bool
}

struct LabDeviceRow: Equatable, Identifiable {
    var id: String
    var name: String
    var kind: LabDeviceKind
    var link: WifiLink
    var detail: String
}

enum LabDeviceRules {
    /// R15: how many devices one session may use.
    static let maxDevicesPerSession = 4

    /// The three words: Connected (a control link is open), Ready (paired and found, no link yet),
    /// Not connected (paired but not found).
    static func link(for status: LabAgentStatus?) -> WifiLink {
        guard let status, status.reachable else { return .notConnected }
        return status.linked ? .connected : .ready
    }

    static func detail(device: LabPairedDevice, status: LabAgentStatus?) -> String {
        guard let status, status.reachable else { return "Not found on the lab network" }
        var parts: [String] = []
        if device.kind == .demo { parts.append("Built into this Mac") }
        if !status.system.isEmpty { parts.append(status.system) }
        if !status.wiredUp { parts.append("Wired link down") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// Rows in the order people expect: Connected, Ready, Not connected, then by name.
    static func rows(devices: [LabPairedDevice], statuses: [String: LabAgentStatus]) -> [LabDeviceRow] {
        func rank(_ link: WifiLink) -> Int {
            switch link { case .connected: return 0; case .ready: return 1; case .notConnected: return 2 }
        }
        return devices
            .map { d -> LabDeviceRow in
                let status = statuses[d.id]
                return LabDeviceRow(id: d.id, name: d.name, kind: d.kind, link: link(for: status),
                                    detail: detail(device: d, status: status))
            }
            .sorted { a, b in
                rank(a.link) != rank(b.link) ? rank(a.link) < rank(b.link)
                    : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    /// Pairing a device that is already paired replaces nothing and adds nothing.
    static func adding(_ device: LabPairedDevice, to devices: [LabPairedDevice]) -> [LabPairedDevice] {
        devices.contains { $0.id == device.id } ? devices : devices + [device]
    }

    static func removing(id: String, from devices: [LabPairedDevice]) -> [LabPairedDevice] {
        devices.filter { $0.id != id }
    }

    /// A device a session can be set up with: paired, whatever its link (it may be switched on later).
    static func selecting(_ id: String, in selected: [String], limit: Int = maxDevicesPerSession) -> [String] {
        if selected.contains(id) { return selected.filter { $0 != id } }
        guard selected.count < limit else { return selected }
        return selected + [id]
    }

    /// Why a device's checkbox cannot be ticked, or nil.
    static func selectBlockReason(id: String, selected: [String], limit: Int = maxDevicesPerSession) -> String? {
        if selected.contains(id) { return nil }
        return selected.count >= limit ? "A session uses at most \(limit) devices. Untick one first." : nil
    }
}
