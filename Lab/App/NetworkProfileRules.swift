//
//  NetworkProfileRules.swift
//
//  The named network presets a session starts each device on (docs/specs/lab.md R17, R18).
//  The values are what the agent will be asked to apply to the Wi-Fi interface (M5);
//  M1 only stores and shows the choice. Pure: Foundation only.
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
            return NetworkProfileValues(downKbps: 50_000, upKbps: 20_000, delayMs: 5, jitterMs: 2, lossPercent: 0)
        case .slow3G:
            return NetworkProfileValues(downKbps: 400, upKbps: 400, delayMs: 400, jitterMs: 100, lossPercent: 1)
        case .patchyWifi:
            return NetworkProfileValues(downKbps: 5_000, upKbps: 2_000, delayMs: 60, jitterMs: 40, lossPercent: 5)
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
    var lossPercent: Int

    var isOffline: Bool { lossPercent >= 100 || (downKbps == 0 && upKbps == 0) }

    var summary: String {
        if isOffline { return "No network" }
        var parts = ["\(Self.rate(downKbps)) down"]
        parts.append("\(delayMs) ms")
        parts.append("\(lossPercent)% loss")
        return parts.joined(separator: " \u{00B7} ")
    }

    /// 400 kbps -> "0.4 Mbps"; 50 000 kbps -> "50 Mbps".
    static func rate(_ kbps: Int) -> String {
        let mbps = Double(kbps) / 1000
        if mbps >= 10 || mbps == mbps.rounded() { return "\(Int(mbps.rounded())) Mbps" }
        return String(format: "%.1f Mbps", mbps)
    }
}
