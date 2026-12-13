//
//  FollowMeRules.swift
//  Greenroom
//
//  Follow me on stage (docs/specs/studio-recording.md, R59): the pure decisions around the camera picture's per-camera
//  option. Which path keeps a camera on the person (Apple's Center Stage when the camera has it, else our Vision
//  crop), how the saved choice is stored, where the crop lands in an image, and the cost line. The framing maths
//  itself is `FollowFraming` (FollowFramingRules.swift). Foundation only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

enum FollowMeRules {

    /// R59.7: Home's one "Follow me" switch covers the cameras the picture uses now: the main camera (One), both
    /// (Two), or the two the auto-switch cuts between.
    static func camerasInUse(mode: CameraMode, main: String?, second: String, switchList: [String]) -> [String] {
        switch mode {
        case .one: return main.map { [$0] } ?? []
        case .two: return ([main].compactMap { $0 } + [second]).filter { !$0.isEmpty }
        case .auto: return Array(switchList.prefix(2))
        }
    }

    /// On only when every camera in use follows (a half-on switch would read as on).
    static func homeIsOn(inUse: [String], following: Set<String>) -> Bool {
        !inUse.isEmpty && inUse.allSatisfy { following.contains($0) }
    }

    /// R59.4: how a camera is kept on the person.
    enum Path: Equatable {
        /// The camera's own Center Stage does it; no crop of ours.
        case centerStage
        /// Vision finds the person and `FollowFraming` crops.
        case vision
    }

    /// R59.4: Center Stage when the device supports it, else the Vision crop.
    static func path(centerStageSupported: Bool) -> Path { centerStageSupported ? .centerStage : .vision }

    // MARK: The saved choice (R59.1): camera ids, one per line

    static func decode(_ saved: String) -> Set<String> {
        Set(saved.split(separator: "\n").map(String.init).filter { !$0.isEmpty })
    }

    static func encode(_ ids: Set<String>) -> String { ids.sorted().joined(separator: "\n") }

    /// `id` switched on or off in `saved`; an empty id (no camera chosen) changes nothing.
    static func setting(_ id: String, on: Bool, in ids: Set<String>) -> Set<String> {
        guard !id.isEmpty else { return ids }
        var out = ids
        if on { out.insert(id) } else { out.remove(id) }
        return out
    }

    // MARK: Where the crop lands

    /// `crop` (normalized, top-left origin, as `FollowFraming.crop`) as a rectangle in a Core Image extent (bottom-left
    /// origin, pixels), kept inside the extent.
    static func pixelRect(crop: CGRect, extent: CGRect) -> CGRect {
        let r = CGRect(x: extent.minX + crop.minX * extent.width,
                       y: extent.minY + (1 - crop.maxY) * extent.height,
                       width: crop.width * extent.width, height: crop.height * extent.height)
        let inside = r.intersection(extent)
        return inside.isNull || inside.isEmpty ? extent : inside
    }

    // MARK: Cost (R59.5)

    /// Counts detection runs and says the average once, after `after` runs.
    struct Cost {
        static let after = 120
        private(set) var runs = 0
        private var nanoseconds: UInt64 = 0
        private(set) var logged = false

        /// The line to log now, nil until the `after`th run (then only once).
        mutating func add(nanoseconds ns: UInt64, label: String) -> String? {
            runs += 1; nanoseconds += ns
            guard !logged, runs >= Self.after else { return nil }
            logged = true
            let ms = Double(nanoseconds) / Double(runs) / 1_000_000
            return String(format: "Follow me (%@): person detection takes %.1f ms a run on average over %d runs.", label, ms, runs)
        }
    }
}
