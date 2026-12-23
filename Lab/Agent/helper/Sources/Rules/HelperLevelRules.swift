//
//  HelperLevelRules.swift
//
//  The pure rules of volume, brightness and Bluetooth (PROTOCOL.md 6.13): what a `device.levels` says, and when it is worth saying.
//
import Foundation

/// The tester Mac's output volume, mute, built-in display brightness (each 0...1) and Bluetooth power. A nil value means
/// this Mac has no such control (`volume` and `muted` are always nil or set together).
struct DeviceLevels: Equatable {
    var volume: Double?
    var muted: Bool?
    var brightness: Double?
    var bluetooth: Bool? = nil

    var message: HostMessage { .deviceLevels(volume: volume, muted: muted, brightness: brightness, bluetooth: bluetooth) }
}

enum LevelRules {
    static let pollSeconds = 1.0
    /// How long after a Bluetooth switch the levels are said again, changed or not.
    static let bluetoothSettleSeconds = 2.0
    /// Smaller moves than this are hardware rounding, not a change.
    static let tolerance = 0.005

    /// Into 0...1; nil for what is not a number.
    static func clamp(_ level: Double) -> Double? {
        level.isFinite ? min(max(level, 0), 1) : nil
    }

    /// The readings of the machine as levels. A volume without a mute switch reports "not muted"; a mute switch without a
    /// volume control reports nothing.
    static func levels(volume: Double?, muted: Bool?, brightness: Double?, bluetooth: Bool? = nil) -> DeviceLevels {
        let v = volume.flatMap(clamp)
        return DeviceLevels(volume: v, muted: v == nil ? nil : (muted ?? false), brightness: brightness.flatMap(clamp), bluetooth: bluetooth)
    }

    /// Whether `new` differs enough from the last one SENT (so a slow drift is still reported in the end).
    static func changed(from last: DeviceLevels?, to new: DeviceLevels) -> Bool {
        guard let last else { return true }
        return last.muted != new.muted || last.bluetooth != new.bluetooth || moved(last.volume, new.volume) || moved(last.brightness, new.brightness)
    }

    private static func moved(_ a: Double?, _ b: Double?) -> Bool {
        switch (a, b) {
        case (nil, nil): false
        case let (a?, b?): abs(a - b) > tolerance
        default: true
        }
    }
}
