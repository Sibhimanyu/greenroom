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

/// A laptop of a lab, by the server's ids.
struct LabOwner: Codable, Equatable {
    var place: String
    var laptop: String
}

enum LabOwnerRules {
    /// CR53: a laptop in a lab is the lab's, also for a Mac paired with it. The server is asked and the answer kept, so
    /// it holds while it cannot be asked. `named`: by Bonjour id, the lab laptops it has just named. `listed`: by lab,
    /// every laptop of the labs it has just listed. A mark goes only when its lab is listed without that laptop: a lab
    /// that is not listed (left, or removed from) says nothing of where the laptop is.
    static func marked(_ devices: [LabPairedDevice], named: [String: LabOwner], listed: [String: Set<String>]) -> [LabPairedDevice] {
        devices.map { device in
            var device = device
            if let owner = named[device.id] { device.labOwner = owner }
            else if let owner = device.labOwner, let laptops = listed[owner.place], !laptops.contains(owner.laptop) { device.labOwner = nil }
            return device
        }
    }
}

/// What is remembered about a paired device (written to devices.json).
struct LabPairedDevice: Codable, Equatable, Identifiable {
    var id: String
    /// CR53: the lab's laptop this one is, as last heard of. While set, the pairing does not count.
    var labOwner: LabOwner? = nil
    var name: String
    /// Seconds since 1970 of the pairing.
    var pairedAt: Double
    /// Seconds since 1970 when it was last found on the network (nil: not since this was recorded).
    var lastSeen: Double? = nil
    /// Its network hardware address, from `device.info`: what Wake needs while it sleeps.
    var mac: String? = nil
    /// The agent version it last said hello with.
    var agentVersion: String? = nil
    /// What it last said it is (`hello` and `device.info`), so its card says so while it is away.
    var os: String? = nil
    var modelName: String? = nil
    var chip: String? = nil
    var osVersion: String? = nil
}

/// What a device last said about itself (the agent's status report).
struct LabAgentStatus: Equatable {
    /// Found on the network right now.
    var reachable: Bool
    /// The host holds an open control link to it.
    var linked: Bool
    /// "macOS 15", "Windows 11", ... (shown in the row's detail line).
    var system: String
    /// From `hello`; empty until it has been heard.
    var agentVersion: String = ""
    /// What macOS has allowed there; nil when it has not said.
    var permissions: HelperPermissions? = nil
    /// Agent 0.1.4 and newer, only while linked: what it can do, and what it says about itself.
    var capabilities = LabCapabilities()
    var info: LabDeviceInfo? = nil
    /// Another host that holds the device (it answered `busy`).
    var holder: String? = nil
    /// The device stopped answering (`LabLivenessRules`): when it was last heard, on the host clock.
    var silentSince: Double? = nil
    /// Its Wi-Fi (`device.network`), only while linked and from an agent that reports it.
    var network: LabNetworkReport? = nil
}

struct LabDeviceRow: Equatable, Identifiable {
    var id: String
    var name: String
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

    static func detail(status: LabAgentStatus?) -> String {
        guard let status, status.reachable else { return "Not found on the network" }
        return status.system
    }

    /// Rows in the order people expect: Connected, Ready, Not connected, then by name.
    static func rows(devices: [LabPairedDevice], statuses: [String: LabAgentStatus]) -> [LabDeviceRow] {
        func rank(_ link: WifiLink) -> Int {
            switch link { case .connected: return 0; case .ready: return 1; case .notConnected: return 2 }
        }
        return devices
            .map { d -> LabDeviceRow in
                let status = statuses[d.id]
                return LabDeviceRow(id: d.id, name: d.name, link: link(for: status),
                                    detail: detail(status: status))
            }
            .sorted { a, b in
                rank(a.link) != rank(b.link) ? rank(a.link) < rank(b.link)
                    : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    static func removing(id: String, from devices: [LabPairedDevice]) -> [LabPairedDevice] {
        devices.filter { $0.id != id }
    }

    /// A nearby device's line.
    static func nearbyDetail(settingUp: Bool) -> String { settingUp ? "Setting up permissions\u{2026}" : "Ready to pair" }

    static func showSetupTitle(name: String) -> String { "Show setup on \(name)" }

    /// Why that button is faded: the device is away, or in a session (the set-up window never opens over one).
    static func showSetupBlockReason(name: String, link: WifiLink, inSession: Bool) -> String? {
        if inSession { return "Setup cannot show during a session. End the session, then press this again." }
        return link == .notConnected ? "\(name) is not on the network. Switch it on, then press this." : nil
    }
}
