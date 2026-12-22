//
//  LabStreamQuality.swift
//
//  The machine window's picture choices (docs/specs/lab-machines.md, "The machine window" → Picture): Quality Auto / Sharp /
//  Smooth, kept per machine, and the displays of a tester who has more than one. Foundation only; tested in
//  Lab/Tests/LabStreamQualityTests.swift.
//
import CoreGraphics
import Foundation

enum LabStreamQuality: String, CaseIterable, Identifiable, Codable {
    case auto, sharp, smooth
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Auto"
        case .sharp: return "Sharp"
        case .smooth: return "Smooth"
        }
    }

    /// What a full session asks for. `maxWidth` is the picture's longest side (`session.start`'s `max_dimension`).
    /// `bitrate` is bits per second; protocol v1 has no field for it (the helper picks its own from the size).
    struct Settings: Equatable {
        var fps: Int
        var maxWidth: Int
        var bitrate: Int
    }

    /// Auto is what every session asks for today. Sharp: more bits, fewer frames. Smooth: more frames, a smaller picture.
    var settings: Settings {
        switch self {
        case .auto: return Settings(fps: 30, maxWidth: 1920, bitrate: 8_000_000)
        case .sharp: return Settings(fps: 15, maxWidth: 2560, bitrate: 12_000_000)
        case .smooth: return Settings(fps: 60, maxWidth: 1280, bitrate: 8_000_000)
        }
    }

    /// Said under the picker while no session carries the choice. TODO(protocol): delete with the hook in
    /// `LabMachineWindow.qualityChanged`.
    static let notSentYet = "Saved for this machine. Not sent to it yet."

    // MARK: Kept per machine

    static func key(machine id: String) -> String { "labStreamQuality.\(id)" }

    static func stored(machine id: String, in defaults: UserDefaults = .standard) -> LabStreamQuality {
        defaults.string(forKey: key(machine: id)).flatMap(LabStreamQuality.init(rawValue:)) ?? .auto
    }

    func store(machine id: String, in defaults: UserDefaults = .standard) {
        if self == .auto { defaults.removeObject(forKey: Self.key(machine: id)) }
        else { defaults.set(rawValue, forKey: Self.key(machine: id)) }
    }
}

/// One of a tester's screens, as the device will report it. `size` is in points, `scale` is pixels per point.
struct LabDisplayInfo: Identifiable, Equatable {
    var id: UInt32
    var name: String
    var size: CGSize
    var scale: CGFloat

    var menuTitle: String {
        "\(name) (\(Int((size.width * scale).rounded())) \u{00D7} \(Int((size.height * scale).rounded())))"
    }
}

enum LabDisplayRules {
    /// The picker is there only when there is a choice.
    static func showsPicker(_ displays: [LabDisplayInfo]) -> Bool { displays.count > 1 }

    /// The chosen display while it is still there, else the first (the device lists the main one first).
    static func selected(_ chosen: UInt32?, in displays: [LabDisplayInfo]) -> UInt32? {
        if let chosen, displays.contains(where: { $0.id == chosen }) { return chosen }
        return displays.first?.id
    }
}
