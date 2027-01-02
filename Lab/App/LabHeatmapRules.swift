//
//  LabHeatmapRules.swift
//
//  Heatmaps of a take, per device (docs/specs/lab.md R43): clicks, pointer movement, and the experimental gaze estimate
//  (R44). Points in 0..1 screen coordinates are binned into a grid (64 columns, rows from the screen's aspect), blurred with
//  a Gaussian and divided by the biggest cell, so 1 is "the most" and 0 "nothing". Clicks weigh 1 each; pointer and gaze
//  positions weigh the time spent there (until the next sample, at most 2 s so a pointer left alone does not drown the
//  map).
//  Foundation only; tested in Lab/Tests/LabHeatmapRulesTests.swift.
//
import Foundation

enum LabHeatmapMode: String, CaseIterable, Identifiable {
    case off, clicks, pointer, gaze
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .clicks: return "Clicks"
        case .pointer: return "Pointer"
        case .gaze: return "Gaze"
        }
    }
    var isExperimental: Bool { self == .gaze }
}

struct LabHeatPoint: Equatable {
    var x: Double
    var y: Double
    var weight: Double
}

struct LabHeatGrid: Equatable {
    var columns: Int
    var rows: Int
    /// Row-major, top row first; 0 to 1.
    var values: [Float]

    var isEmpty: Bool { !values.contains { $0 > 0 } }
}

enum LabHeatmapRules {
    static let columns = 64
    /// The longest a single sample counts for, in ms.
    static let dwellCapMs = 2000
    /// The blur's reach, in grid cells (standard deviation).
    static func sigma(_ mode: LabHeatmapMode) -> Double {
        switch mode {
        case .clicks: return 1.6
        case .pointer: return 2.0
        case .gaze: return 3.0          // the estimate is a few cm out: smear it to say so
        case .off: return 1
        }
    }

    // MARK: Points

    /// A position sample: time in ms, 0..1 coordinates.
    struct Sample: Equatable { var t: Int; var x: Double; var y: Double }

    /// Each sample weighs the seconds until the next one, capped at `dwellCapMs`.
    static func dwellPoints(_ samples: [Sample], lastSampleMs: Int = 100) -> [LabHeatPoint] {
        guard !samples.isEmpty else { return [] }
        var out: [LabHeatPoint] = []
        for (i, s) in samples.enumerated() {
            let next = i + 1 < samples.count ? samples[i + 1].t : s.t + lastSampleMs
            let to = min(next, s.t + dwellCapMs)
            guard to > s.t, s.x.isFinite, s.y.isFinite else { continue }
            out.append(LabHeatPoint(x: s.x, y: s.y, weight: Double(to - s.t) / 1000))
        }
        return out
    }

    static func pointerPoints(_ track: LabPointerTrack) -> [LabHeatPoint] {
        dwellPoints(track.t.indices.map { Sample(t: track.t[$0], x: track.x[$0], y: track.y[$0]) })
    }

    static func clickPoints(_ clicks: [LabPointerClick]) -> [LabHeatPoint] {
        clicks.filter { $0.x.isFinite && $0.y.isFinite }.map { LabHeatPoint(x: $0.x, y: $0.y, weight: 1) }
    }

    // MARK: Grid

    /// 64 columns; rows follow the screen (36 for 16:9).
    static func gridSize(aspect: Double) -> (columns: Int, rows: Int) {
        let a = aspect.isFinite && aspect > 0.2 ? aspect : 16.0 / 9
        return (columns, max(1, Int((Double(columns) / a).rounded())))
    }

    /// Weighted counts per cell. A point outside 0..1 is dropped.
    static func bin(_ points: [LabHeatPoint], columns: Int, rows: Int) -> [Float] {
        var cells = [Float](repeating: 0, count: columns * rows)
        for p in points where p.x >= 0 && p.x <= 1 && p.y >= 0 && p.y <= 1 && p.weight > 0 {
            let c = min(columns - 1, Int(p.x * Double(columns)))
            let r = min(rows - 1, Int(p.y * Double(rows)))
            cells[r * columns + c] += Float(p.weight)
        }
        return cells
    }

    /// A separable Gaussian, `sigma` in cells, edges clamped (nothing leaks in from outside the screen).
    static func blur(_ cells: [Float], columns: Int, rows: Int, sigma: Double) -> [Float] {
        guard sigma > 0.01, cells.count == columns * rows else { return cells }
        let radius = max(1, Int((sigma * 3).rounded(.up)))
        var kernel = (-radius...radius).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        let total = kernel.reduce(0, +)
        kernel = kernel.map { $0 / total }
        var horizontal = [Float](repeating: 0, count: cells.count)
        for r in 0..<rows {
            for c in 0..<columns {
                var acc: Float = 0
                for k in -radius...radius {
                    let cc = c + k
                    guard cc >= 0, cc < columns else { continue }
                    acc += cells[r * columns + cc] * kernel[k + radius]
                }
                horizontal[r * columns + c] = acc
            }
        }
        var out = [Float](repeating: 0, count: cells.count)
        for r in 0..<rows {
            for c in 0..<columns {
                var acc: Float = 0
                for k in -radius...radius {
                    let rr = r + k
                    guard rr >= 0, rr < rows else { continue }
                    acc += horizontal[rr * columns + c] * kernel[k + radius]
                }
                out[r * columns + c] = acc
            }
        }
        return out
    }

    /// Divides by the biggest cell. Nothing in, nothing out.
    static func normalise(_ cells: [Float]) -> [Float] {
        guard let peak = cells.max(), peak > 0 else { return cells.map { _ in 0 } }
        return cells.map { $0 / peak }
    }

    static func grid(points: [LabHeatPoint], aspect: Double, sigma: Double) -> LabHeatGrid {
        let size = gridSize(aspect: aspect)
        let binned = bin(points, columns: size.columns, rows: size.rows)
        return LabHeatGrid(columns: size.columns, rows: size.rows,
                           values: normalise(blur(binned, columns: size.columns, rows: size.rows, sigma: sigma)))
    }

    /// `factor` times the cells each way, each new one interpolated between its neighbours, so a map stretched over a large
    /// picture has no visible cells.
    static func upsample(_ grid: LabHeatGrid, by factor: Int) -> LabHeatGrid {
        guard factor > 1, grid.columns > 0, grid.rows > 0, grid.values.count == grid.columns * grid.rows else { return grid }
        let columns = grid.columns * factor, rows = grid.rows * factor
        var out = [Float](repeating: 0, count: columns * rows)
        func span(_ i: Int, _ count: Int) -> (Int, Int, Float) {
            let at = min(max((Float(i) + 0.5) / Float(factor) - 0.5, 0), Float(count - 1))
            let low = Int(at)
            return (low, min(low + 1, count - 1), at - Float(low))
        }
        for r in 0..<rows {
            let (top, bottom, down) = span(r, grid.rows)
            for c in 0..<columns {
                let (left, right, across) = span(c, grid.columns)
                let a = grid.values[top * grid.columns + left] * (1 - across) + grid.values[top * grid.columns + right] * across
                let b = grid.values[bottom * grid.columns + left] * (1 - across) + grid.values[bottom * grid.columns + right] * across
                out[r * columns + c] = a * (1 - down) + b * down
            }
        }
        return LabHeatGrid(columns: columns, rows: rows, values: out)
    }

    // MARK: Colour

    struct RGBA: Equatable { var r: Double; var g: Double; var b: Double; var a: Double }

    /// The ramp, 0 to 1. DESIGN.md has no data ramp yet (open drift in docs/specs/lab.md R43): this one avoids brand green
    /// (a fill meaning "on this Mac") and amber (meaning "leaves this Mac"), so it runs transparent, violet, rose, coral, cream.
    static let stops: [(at: Double, color: RGBA)] = [
        (0.00, RGBA(r: 0.357, g: 0.165, b: 0.525, a: 0)),
        (0.25, RGBA(r: 0.357, g: 0.165, b: 0.525, a: 0.43)),     // #5B2A86
        (0.55, RGBA(r: 0.839, g: 0.271, b: 0.478, a: 0.67)),     // #D6457A
        (0.80, RGBA(r: 1.000, g: 0.549, b: 0.353, a: 0.80)),     // #FF8C5A
        (1.00, RGBA(r: 1.000, g: 0.886, b: 0.698, a: 0.90)),     // #FFE2B2
    ]

    static func color(_ value: Double) -> RGBA {
        let v = min(max(value, 0), 1)
        if v < 0.03 { return RGBA(r: stops[0].color.r, g: stops[0].color.g, b: stops[0].color.b, a: 0) }
        for i in 1..<stops.count where v <= stops[i].at {
            let a = stops[i - 1], b = stops[i]
            let f = (v - a.at) / (b.at - a.at)
            func mix(_ p: Double, _ q: Double) -> Double { p + (q - p) * f }
            return RGBA(r: mix(a.color.r, b.color.r), g: mix(a.color.g, b.color.g), b: mix(a.color.b, b.color.b), a: mix(a.color.a, b.color.a))
        }
        return stops[stops.count - 1].color
    }

    // MARK: Words

    /// "Take 2 Pixel Clicks heatmap.png", "Take 2 Pixel Gaze (Experimental) heatmap.png".
    static func exportName(take: String, device: String, mode: LabHeatmapMode, place: String? = nil) -> String {
        let raw = [take, device, mode.title + (mode.isExperimental ? " (Experimental)" : ""), "heatmap", place].compactMap { $0 }.joined(separator: " ")
        let safe = raw.unicodeScalars.map { "/:\\".unicodeScalars.contains($0) || CharacterSet.controlCharacters.contains($0) ? "-" : Character($0) }
        return String(safe) + ".png"
    }

    /// Of one map, its own; of several, all their names.
    static func exportName(take: String, device: String, modes: [LabHeatmapMode], place: String? = nil) -> String {
        guard modes.count > 1 else { return exportName(take: take, device: device, mode: modes.first ?? .clicks, place: place) }
        let name = LabHeatWords.names(modes) + (modes.contains(.gaze) ? " (Experimental)" : "")
        let raw = [take, device, name, "heatmap", place].compactMap { $0 }.joined(separator: " ")
        let safe = raw.unicodeScalars.map { "/:\\".unicodeScalars.contains($0) || CharacterSet.controlCharacters.contains($0) ? "-" : Character($0) }
        return String(safe) + ".png"
    }

    static func caption(take: String, device: String, modes: [LabHeatmapMode], place: String? = nil) -> String {
        guard modes.count > 1 else { return caption(take: take, device: device, mode: modes.first ?? .clicks, place: place) }
        var line = "\(take) \u{00B7} \(device) \u{00B7} \(LabHeatWords.names(modes)) heatmap"
        if let place { line += " \u{00B7} \(place)" }
        if modes.contains(.gaze) { line += " \u{00B7} Experimental" }
        return line
    }

    /// The line printed on an exported picture.
    static func caption(take: String, device: String, mode: LabHeatmapMode, place: String? = nil) -> String {
        var line = "\(take) \u{00B7} \(device) \u{00B7} \(mode.title) heatmap"
        if let place { line += " \u{00B7} \(place)" }
        if mode.isExperimental { line += " \u{00B7} Experimental" }
        return line
    }

    struct Note: Equatable {
        var text: String
        var isWarning: Bool
    }

    /// The gaze map's quality line. `errorPercent` is the calibration error in percent of the screen's width.
    static let largeGazeErrorPercent = 15.0
    /// `honest`: the error was checked on dots left out of the fit (files from before have the flattering figure measured
    /// on the dots themselves). `basic`: no gaze model read this take.
    static func gazeNote(calibrationErrorPercent: Double?, hasGaze: Bool, honest: Bool = true, basic: Bool = false) -> Note {
        if !hasGaze { return Note(text: "No gaze was estimated for this device: it needs Calibrate gaze on this machine and a camera that saw the face.", isWarning: true) }
        guard let e = calibrationErrorPercent else {
            return Note(text: "This take was not calibrated, so the gaze map is not reliable.", isWarning: true)
        }
        var text = "Gaze error about \(Int(e.rounded()))% of the screen\u{2019}s width"
        text += honest ? ", checked on calibration dots left out of the fit." : ", measured on the calibration dots themselves. The real error is larger."
        if basic { text += " Basic method: no gaze model read this take." }
        if e > largeGazeErrorPercent { return Note(text: text + " That is large: read the map as a rough guide only.", isWarning: true) }
        return Note(text: text, isWarning: false)
    }

    static func emptyWords(_ mode: LabHeatmapMode) -> String {
        switch mode {
        case .clicks: return "No clicks in this take."
        case .pointer: return "The pointer was not seen in this take."
        case .gaze: return "No gaze estimate in this take."
        case .off: return ""
        }
    }
}
