//
//  NetworkProfileRules.swift
//
//  The named network presets a session starts each device on (docs/specs/lab.md R17, R18).
//  The values are what the agent is asked to apply to the Wi-Fi interface (M5). They are the agent's own
//  (Lab/Agent/src/shaping.rs, PROTOCOL.md section 6.4), so what the menu shows before the device confirms is what the
//  device will say it applied. A custom profile (`LabCustomProfile`, `LabProfileChoice`) carries its own values within
//  the agent's limits. Pure: Foundation only.
//
import Foundation

enum LabNetworkPreset: String, Codable, CaseIterable, Equatable, Identifiable {
    case goodWifi, slow3G, patchyWifi, offline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .goodWifi: return "Good Wi-Fi"
        case .slow3G: return "Slow 3G"
        case .patchyWifi: return "Patchy Wi-Fi"
        case .offline: return "Offline"
        }
    }

    static let `default`: LabNetworkPreset = .goodWifi

    var values: NetworkProfileValues {
        switch self {
        case .goodWifi:
            return NetworkProfileValues(downKbps: 30_000, upKbps: 15_000, delayMs: 10, jitterMs: 2, lossPercent: 0)
        case .slow3G:
            return NetworkProfileValues(downKbps: 400, upKbps: 400, delayMs: 400, jitterMs: 50, lossPercent: 0.5)
        case .patchyWifi:
            return NetworkProfileValues(downKbps: 5_000, upKbps: 2_000, delayMs: 80, jitterMs: 60, lossPercent: 8)
        case .offline:
            return NetworkProfileValues(downKbps: 0, upKbps: 0, delayMs: 0, jitterMs: 0, lossPercent: 100)
        }
    }

    /// One line under the name: "0.4 Mbps down · 400 ms · 1% loss".
    var summary: String { values.summary }
}

struct NetworkProfileValues: Codable, Equatable {
    var downKbps: Int
    var upKbps: Int
    var delayMs: Int
    var jitterMs: Int
    /// 0 to 100; the agent confirms fractions (Slow 3G loses 0.5 %).
    var lossPercent: Double

    var isOffline: Bool { lossPercent >= 100 || (downKbps == 0 && upKbps == 0) }

    var summary: String {
        if isOffline { return "No network" }
        var parts = ["\(Self.rate(downKbps)) down"]
        parts.append("\(delayMs) ms")
        parts.append("\(Self.percent(lossPercent)) loss")
        return parts.joined(separator: " \u{00B7} ")
    }

    /// 8 -> "8%", 0.5 -> "0.5%".
    static func percent(_ v: Double) -> String {
        v == v.rounded() ? "\(Int(v))%" : String(format: "%.1f%%", v)
    }

    /// 400 kbps -> "0.4 Mbps"; 50 000 kbps -> "50 Mbps".
    static func rate(_ kbps: Int) -> String {
        let mbps = Double(kbps) / 1000
        if mbps >= 10 || mbps == mbps.rounded() { return "\(Int(mbps.rounded())) Mbps" }
        return String(format: "%.1f Mbps", mbps)
    }
}

/// A profile the observer typed in (docs/specs/lab.md R38). The limits are the agent's (PROTOCOL.md section 6.4): the
/// agent answers `bad_profile` outside them, so the editor stops it first and says which field is wrong.
struct LabCustomProfile: Codable, Equatable {
    var name: String
    var values: NetworkProfileValues

    static let nameLimit = 40
    static let rateRange = 8...1_000_000
    static let delayRange = 0...10_000
    static let jitterRange = 0...5_000
    static let lossRange = 0.0...100.0

    static let starting = LabCustomProfile(name: "Custom", values: NetworkProfileValues(downKbps: 2_000, upKbps: 500, delayMs: 60, jitterMs: 30, lossPercent: 3))

    /// A rate of 0 means unlimited; anything else must be 8 to 1 000 000 kbps.
    static func rateIsValid(_ kbps: Int) -> Bool { kbps == 0 || rateRange.contains(kbps) }

    /// The first thing wrong, in the words the editor shows under the fields; nil when the agent will take it.
    var blockReason: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give the profile a name." }
        if !Self.rateIsValid(values.downKbps) { return "Download must be 0 (no limit) or 8 to 1,000,000 kbps." }
        if !Self.rateIsValid(values.upKbps) { return "Upload must be 0 (no limit) or 8 to 1,000,000 kbps." }
        if !Self.delayRange.contains(values.delayMs) { return "Delay must be 0 to 10,000 ms each way." }
        if !Self.jitterRange.contains(values.jitterMs) { return "Jitter must be 0 to 5,000 ms." }
        if !values.lossPercent.isFinite || !Self.lossRange.contains(values.lossPercent) { return "Loss must be 0 to 100 percent." }
        return nil
    }

    /// The name as sent: trimmed, at most 40 characters.
    var cleanName: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nameLimit)) }
}

/// What a device's network is set to: one of the four presets or a custom profile.
enum LabProfileChoice: Equatable {
    case preset(LabNetworkPreset)
    case custom(LabCustomProfile)

    var title: String {
        switch self {
        case .preset(let p): return p.title
        case .custom(let c): return c.cleanName.isEmpty ? "Custom" : c.cleanName
        }
    }

    var values: NetworkProfileValues {
        switch self {
        case .preset(let p): return p.values
        case .custom(let c): return c.values
        }
    }

    var summary: String { values.summary }

    /// What the event log calls it: the preset's key, or "custom" (the name goes in the title).
    var eventKey: String {
        switch self {
        case .preset(let p): return p.rawValue
        case .custom: return "custom"
        }
    }
}
