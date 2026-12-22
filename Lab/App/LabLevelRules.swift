//
//  LabLevelRules.swift
//
//  The tester Mac's volume and brightness, as the host shows and sends them (docs/specs/lab.md R49). Values are 0 to 1; a
//  value the device cannot report is nil and its control is off. Pure: Foundation only; tested in
//  Lab/Tests/LabLevelRulesTests.swift.
//
import Foundation

struct LabDeviceLevels: Equatable {
    var volume: Double?
    var muted: Bool?
    var brightness: Double?

    /// Nothing to show: the helper went away, or the Mac has neither.
    var isEmpty: Bool { volume == nil && brightness == nil }
}

enum LabLevelRules {
    /// While a slider is dragged, a value goes out at most this often; letting go always sends.
    static let sendInterval: TimeInterval = 0.1

    static func clamp(_ level: Double) -> Double { level.isFinite ? min(1, max(0, level)) : 0 }

    static func percent(_ level: Double) -> String { "\(Int((clamp(level) * 100).rounded()))%" }

    /// Why the whole popover is off, nil when the device has reported something.
    static func blockReason(name: String, connected: Bool, levels: LabDeviceLevels?) -> String? {
        if !connected { return "\(name) is not connected." }
        if levels?.isEmpty != false { return "\(name) does not report volume or brightness. Update its agent to 0.1.3 or later." }
        return nil
    }

    static let noVolume = "Not available: this sound output has no volume control."
    static let noBrightness = "Not available: only a built-in display can be dimmed."
}
