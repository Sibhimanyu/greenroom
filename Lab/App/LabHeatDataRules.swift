//
//  LabHeatDataRules.swift
//
//  What a heatmap says about its own data: the player's modes, whether a machine's clicks and pointer can be read at all
//  (Input Monitoring), why a map is empty, and where a 0..1 point lands on the picture. The live map, the player and the
//  take log use these same words and rules. Foundation and CoreGraphics only; tested in Lab/Tests/LabHeatDataRulesTests.swift.
//
import CoreGraphics
import Foundation

/// The player's heatmap: off, building with the playhead, or everything at once.
enum LabPlayerHeatMode: String, CaseIterable, Identifiable {
    case off, live, whole
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .live: return "Live"
        case .whole: return "Whole take"
        }
    }
    var menuTitle: String { self == .live ? "Live (builds as it plays)" : title }
}

enum LabInputRules {
    /// True when the machine's clicks and pointer cannot reach this Mac: Input Monitoring is off, or its input log
    /// stopped or never started.
    static func unavailable(permission: Bool?, lost: Bool) -> Bool { permission == false || lost }

    /// What `input.state` says in the take's log, nil when the machine has told nothing yet.
    static func status(permission: Bool?, lost: Bool) -> String? {
        if unavailable(permission: permission, lost: lost) { return "off" }
        return permission == nil ? nil : "on"
    }

    /// Did the take record that `device`'s input was not being read? Takes made before `input.state` have the refused
    /// permission or the lost `input` source.
    static func wasOff(_ events: [LabEvent], device: String?) -> Bool {
        events.contains { e in
            guard e.device == device else { return false }
            switch e.kind {
            case .inputState: return e.payload.status == "off"
            case .permissionDenied: return e.payload.detail == "input"
            case .deviceLost: return e.payload.reason?.hasPrefix("input") ?? false
            default: return false
            }
        }
    }

    /// The helper's refusal is a sentence or the bare word.
    static func isRefusal(_ reason: String) -> Bool { reason == "denied" || reason.hasPrefix("Input Monitoring is off") }

    static func cause(machine: String, mac: Bool) -> String {
        mac ? "Input Monitoring was off on \(machine)." : "\(machine) could not read clicks and keys."
    }

    /// Over a live machine, or while it records.
    static func liveWords(machine: String, mac: Bool, recording: Bool) -> String {
        let why = mac ? "Input Monitoring is off on \(machine)." : "\(machine) cannot read clicks and keys."
        return (recording ? "Clicks and pointer are not being recorded. " : "No clicks or pointer to map. ") + why
    }
}

enum LabHeatWords {
    /// Why the take has nothing for this map, nil when it has.
    static func noData(source: LabHeatmapMode, hasSource: Bool, hasInput: Bool, inputWasOff: Bool, machine: String, mac: Bool) -> String? {
        if hasSource || source == .off { return nil }
        if source == .gaze { return "No gaze estimate in this take." }
        if hasInput { return LabHeatmapRules.emptyWords(source) }
        let cause = inputWasOff ? LabInputRules.cause(machine: machine, mac: mac)
            : "Nothing was clicked or moved on \(machine) while it recorded."
        return "No clicks or pointer data in this take. " + cause
    }

    /// The line over the picture while a map is on and the take has data for it.
    static func badge(source: LabHeatmapMode, mode: LabPlayerHeatMode, shown: Int, clicks: Int, firstMs: Int?) -> String {
        let name = source == .gaze ? "Gaze (Experimental)" : source.title
        if mode == .live, shown == 0 {
            guard let firstMs else { return "\(name): nothing yet" }
            return "\(name): nothing yet. Starts at \(ChatLogRules.clock(ms: firstMs))."
        }
        let span = mode == .whole ? " in the whole take" : " so far"
        let count = "\(clicks) \(clicks == 1 ? "click" : "clicks")"
        switch source {
        case .clicks: return count + span
        case .pointer: return "Pointer and \(count)" + span
        default: return name + span
        }
    }
}

enum LabHeatPlace {
    /// Where a 0..1 screen point lands in `picture`, the rect the video is drawn in (aspect fit, top-left origin).
    static func point(x: Double, y: Double, in picture: CGRect) -> CGPoint {
        CGPoint(x: picture.minX + CGFloat(x) * picture.width, y: picture.minY + CGFloat(y) * picture.height)
    }
}
