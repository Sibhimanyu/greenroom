//
//  LabPanelRules.swift
//
//  The session's side panel (docs/specs/lab-crew.md CR47): its four segments, and what the live heatmap shows. Pure;
//  tested in Lab/Tests/LabPanelRulesTests.swift.
//
import Foundation

enum LabPanelTab: String, CaseIterable, Identifiable {
    case crew, test, heatmap, laptop

    var id: String { rawValue }
    var title: String {
        switch self {
        case .crew: return "Crew"
        case .test: return "Test"
        case .heatmap: return "Heatmap"
        case .laptop: return "Laptop"
        }
    }
    var symbol: String {
        switch self {
        case .crew: return "person"
        case .test: return "flask"
        case .heatmap: return "eye"
        case .laptop: return "laptopcomputer"
        }
    }
}

/// How far back the live heatmap looks.
enum LabHeatSince: String, CaseIterable, Identifiable {
    case recent, start

    static let recentMs = 30_000
    var id: String { rawValue }
    var title: String { self == .recent ? "Last 30 seconds" : "Since the start" }
    /// The first time counted, seen at `nowMs`.
    func fromMs(nowMs: Int) -> Int { self == .recent ? nowMs - Self.recentMs : Int.min }
}

struct LabHeatTint: Equatable, CustomStringConvertible {
    var red, green, blue: Double
    var description: String { "\(red) \(green) \(blue)" }
}

/// What the live heatmap shows: any mix of clicks, pointer and gaze.
struct LabHeatShow: Equatable {
    static let kindsOffered: [LabHeatmapMode] = [.clicks, .pointer, .gaze]

    var kinds: Set<LabHeatmapMode> = []
    var since: LabHeatSince = .recent

    var ordered: [LabHeatmapMode] { Self.kindsOffered.filter(kinds.contains) }
    /// Shows something the laptop needs its input permission for.
    var readsInput: Bool { kinds.contains(.clicks) || kinds.contains(.pointer) }

    mutating func set(_ kind: LabHeatmapMode, _ on: Bool) {
        if on { kinds.insert(kind) } else { kinds.remove(kind) }
    }

    /// The same colours as the website's key.
    static func tint(_ kind: LabHeatmapMode) -> LabHeatTint {
        switch kind {
        case .clicks: return LabHeatTint(red: 0.894, green: 0.341, blue: 0.239)
        case .pointer: return LabHeatTint(red: 0.486, green: 0.306, blue: 0.761)
        case .gaze, .off: return LabHeatTint(red: 0.086, green: 0.502, blue: 0.659)
        }
    }

    /// Under a switch's name.
    static func line(_ kind: LabHeatmapMode, clicks: Int, gaze: LabGazeQuality?) -> String {
        switch kind {
        case .clicks: return "\(clicks) click\(clicks == 1 ? "" : "s")"
        case .pointer: return "Where it rests"
        case .gaze: return gaze.map { "Calibrated, \($0.rawValue)" } ?? "Not calibrated. Calibrate gaze in Test."
        case .off: return ""
        }
    }
}

/// A note as the Crew segment shows it.
struct LabSessionNote: Equatable, Identifiable {
    var id: UUID
    var time: String
    var tag: LabTag?
    var tagName: String
    var text: String
}

/// The laptop's power modes (PROTOCOL.md 6.28), as drawn.
enum LabPowerMode: String, CaseIterable {
    case low, auto, high
    var title: String { self == .low ? "Low power" : self == .auto ? "Automatic" : "High power" }
    /// Only those the laptop has, in the order drawn.
    static func offered(_ has: [String]?) -> [LabPowerMode] { allCases.filter { has?.contains($0.rawValue) == true } }
}
