//
//  LabLevelRules.swift
//
//  The tester Mac's volume, brightness and Bluetooth, as the host shows and sends them (docs/specs/lab.md R49). Values are 0 to 1; a
//  value the device cannot report is nil and its control is off. Pure: Foundation only; tested in
//  Lab/Tests/LabLevelRulesTests.swift.
//
import Foundation

struct LabDeviceLevels: Equatable {
    var volume: Double?
    var muted: Bool?
    var brightness: Double?
    /// The Bluetooth controller's power (`true` on), nil when the device cannot say.
    var bluetooth: Bool? = nil

    /// Nothing to show: the helper went away, or the Mac has none of them.
    var isEmpty: Bool { volume == nil && brightness == nil && bluetooth == nil }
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

/// The Bluetooth switch (PROTOCOL.md 6.13).
enum LabBluetoothRules {
    /// What the switch shows. nil hides it: the machine does not offer the control, or has not said how it is set.
    static func state(_ capabilities: LabCapabilities, _ levels: LabDeviceLevels?) -> Bool? {
        capabilities.has(.bluetooth) ? levels?.bluetooth : nil
    }

    /// Said beside the switch: turning it off can take the tester's own keyboard or headphones with it.
    static let caution = "Off also disconnects its Bluetooth keyboard, mouse and headphones."

    /// For several machines: how many are on and off now.
    static func summary(_ states: [Bool]) -> String {
        let on = states.filter { $0 }.count, off = states.count - on
        if off == 0 { return on == 1 ? "On now" : "All \(on) are on" }
        if on == 0 { return off == 1 ? "Off now" : "All \(off) are off" }
        return "\(on) on, \(off) off"
    }
}
