//
//  LabTileStateRules.swift
//
//  What a control-room tile says when it has a problem or is waiting, and the gaze calibration's words
//  (docs/specs/lab-ux.md, "A tile" and "Gaze calibration"). A problem covers the picture, dimmed, with one amber line that
//  names what to do; calibration shows "Calibrating gaze\u{2026} 4 of 9", then "Gaze calibrated", or in amber that it was rough.
//  Pure: Foundation only; tested in Lab/Tests/LabTileStateRulesTests.swift.
//
import Foundation

enum LabTileStateRules {
    struct Overlay: Equatable {
        var text: String
        /// Amber (`Brand.netText`): something the observer may need to act on. Otherwise quiet secondary text.
        var isAmber: Bool
        /// A glyph name.
        var symbol: String
        /// Whether the picture under it is dimmed (a problem) or simply not there yet.
        var dimsPicture: Bool
    }

    /// The overlay for a tile, nil when the picture is live and fine. `takeRunning` makes a lost device amber.
    static func overlay(link: WifiLink, hasScreen: Bool, problem: String?, takeRunning: Bool, wasConnected: Bool) -> Overlay? {
        if let problem, !problem.isEmpty {
            return Overlay(text: problem, isAmber: true, symbol: "exclamationmark.triangle", dimsPicture: hasScreen)
        }
        switch link {
        case .connected:
            return hasScreen ? nil : Overlay(text: "Waiting for the screen\u{2026}", isAmber: false, symbol: "display", dimsPicture: false)
        case .ready:
            return Overlay(text: "Found on the network. Connecting\u{2026}", isAmber: false, symbol: "display", dimsPicture: hasScreen)
        case .notConnected:
            if wasConnected {
                return Overlay(text: "Lost connection. Reconnecting\u{2026}", isAmber: true, symbol: "wifi.exclamationmark", dimsPicture: true)
            }
            return Overlay(text: "Not found on the network. Start grlab on this laptop and join the same Wi-Fi.",
                           isAmber: takeRunning, symbol: "display.trianglebadge.exclamationmark", dimsPicture: false)
        }
    }

    /// The status dot's meaning on the tile header.
    enum Dot: Equatable { case connected, waiting, problem }

    static func dot(link: WifiLink, problem: String?) -> Dot {
        if problem != nil { return .problem }
        switch link { case .connected: return .connected; case .ready: return .waiting; case .notConnected: return .problem }
    }

    static func dotWords(_ dot: Dot) -> String {
        switch dot { case .connected: return "Connected"; case .waiting: return "Connecting"; case .problem: return "Problem" }
    }
}

/// A tile's gaze calibration (experimental): where it is and what to say.
enum LabGazeTileState: Equatable {
    case none
    /// `step` of `total`, an estimate from the dots' dwell time (the device reports only when it is done).
    case calibrating(step: Int, total: Int)
    case done
    /// The device stopped before the last dot (Esc, or it never answered).
    case cutShort
    /// The estimate afterwards: calibration error in percent of the screen's width.
    case measured(errorPercent: Double)
}

enum LabGazeTileRules {
    /// The dim intro card of the device takes this long before the first dot.
    static let introSeconds = 3.0

    /// Which dot (1 based) is probably showing `elapsed` seconds after the command, `dwellMs` each.
    static func step(elapsed: Double, dwellMs: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        let sinceDots = max(0, elapsed - introSeconds)
        return min(total, max(1, Int(sinceDots / max(0.1, Double(dwellMs) / 1000)) + 1))
    }

    struct Caption: Equatable {
        var text: String
        var isAmber: Bool
    }

    /// The tile caption under the picture, nil for none. `label` is the tester's label.
    static func caption(_ state: LabGazeTileState, label: String) -> Caption? {
        switch state {
        case .none, .calibrating: return nil
        case .done: return Caption(text: "Gaze calibrated", isAmber: false)
        case .cutShort: return Caption(text: "\(label) skipped calibration", isAmber: false)
        case .measured(let e):
            if e > LabHeatmapRules.largeGazeErrorPercent {
                return Caption(text: "Gaze calibration was rough. Ask \(label) to sit square to the camera and try again.", isAmber: true)
            }
            return Caption(text: "Gaze calibrated", isAmber: false)
        }
    }

    /// The words over the dimmed picture while it runs.
    static func progressWords(step: Int, total: Int) -> String { "Calibrating gaze\u{2026} \(step) of \(total)" }
}
