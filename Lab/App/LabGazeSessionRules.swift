//
//  LabGazeSessionRules.swift
//
//  EXPERIMENTAL gaze (R44), one click: what one machine's gaze is doing (waiting for the camera, calibrating, ready),
//  what moves it on, the words for how good the calibration is, the card's chip, when a calibrated machine needs doing
//  again, and the smoothing of the live estimate. Foundation only; tested in Lab/Tests/LabGazeSessionRulesTests.swift.
//
import Foundation

enum LabGazeQuality: String, Equatable {
    case good, fair, rough

    /// `error`: percent of the screen's width. Above `LabHeatmapRules.largeGazeErrorPercent` is rough.
    static func of(errorPercent error: Double) -> LabGazeQuality {
        if error <= 7 { return .good }
        return error <= LabHeatmapRules.largeGazeErrorPercent ? .fair : .rough
    }
}

/// A tile's gaze: where it is.
enum LabGazeTileState: Equatable {
    case none
    /// Asked for; the camera is not here because the tester's Mac has not allowed it.
    case waitingPermission
    /// Asked for; the full session with the camera is starting.
    case waitingCamera(sinceMs: Int)
    /// `step` of `total`, an estimate from the dots' dwell time (the device reports only when it is done).
    case calibrating(step: Int, total: Int)
    /// The dots are done; the fit is being made.
    case fitting
    case ready(errorPercent: Double)
    case failed(LabGazeFailure)

    /// Gaze wants the camera: the machine keeps a full session.
    var isActive: Bool {
        switch self {
        case .none, .failed: return false
        default: return true
        }
    }
    var isReady: Bool { if case .ready = self { return true }; return false }
}

enum LabGazeFailure: String, Equatable {
    case skipped = "skipped"
    case noAnswer = "no answer"
    case noCamera = "no camera"
    case noFace = "face not seen well enough"
    case disconnected = "connection lost"
}

enum LabGazeFlow {
    /// How long a camera may take to arrive (permission aside).
    static let cameraWaitMs = 20_000

    enum Input: Equatable {
        /// The observer asked (Calibrate or Recalibrate).
        case request(nowMs: Int)
        /// The observer turned gaze off.
        case off
        /// The 10 Hz look at the machine.
        case look(cameraReady: Bool, permissionMissing: Bool, nowMs: Int)
        /// The device finished (or cut short) the dots.
        case dots(completed: Bool)
        case skipped
        case noAnswer
        case fitted(errorPercent: Double?)
        case disconnected
    }

    struct Step: Equatable {
        var state: LabGazeTileState
        /// Send the calibration to the device now.
        var send = false
    }

    static func next(_ state: LabGazeTileState, _ input: Input, total: Int) -> Step {
        switch (state, input) {
        case let (_, .request(now)):
            switch state {
            case .calibrating, .fitting, .waitingCamera, .waitingPermission: return Step(state: state)
            default: return Step(state: .waitingCamera(sinceMs: now))
            }
        case (_, .off):
            return Step(state: .none)
        case let (.waitingCamera(since), .look(ready, noPermission, now)):
            if ready { return Step(state: .calibrating(step: 1, total: total), send: true) }
            if noPermission { return Step(state: .waitingPermission) }
            if now - since > cameraWaitMs { return Step(state: .failed(.noCamera)) }
            return Step(state: state)
        case let (.waitingPermission, .look(ready, noPermission, now)):
            if ready { return Step(state: .calibrating(step: 1, total: total), send: true) }
            // Allowed now: the camera gets its usual time to arrive.
            return Step(state: noPermission ? state : .waitingCamera(sinceMs: now))
        case let (.calibrating, .dots(completed)):
            return Step(state: completed ? .fitting : .failed(.skipped))
        case (.calibrating, .skipped):
            return Step(state: .failed(.skipped))
        case (.calibrating, .noAnswer):
            return Step(state: .failed(.noAnswer))
        case let (.fitting, .fitted(error)):
            return Step(state: error.map { .ready(errorPercent: $0) } ?? .failed(.noFace))
        case (.calibrating, .disconnected), (.fitting, .disconnected):
            return Step(state: .failed(.disconnected))
        default:
            // A calibration that stands stays through a lost link.
            return Step(state: state)
        }
    }
}

enum LabGazeText {
    /// The words for the window and the inspector, nil when there is nothing to say.
    static func status(_ state: LabGazeTileState, machine: String) -> String? {
        switch state {
        case .none: return nil
        case .waitingPermission: return "Waiting for camera permission on \(machine)"
        case .waitingCamera: return "Starting the camera on \(machine)\u{2026}"
        case let .calibrating(step, total): return LabGazeTileRules.progressWords(step: step, total: total)
        case .fitting: return "Working out the gaze\u{2026}"
        case .ready(let e): return "Gaze ready: \(LabGazeQuality.of(errorPercent: e).rawValue)"
        case .failed(let why): return "Gaze calibration failed: \(why.rawValue)"
        }
    }

    /// The card's chip: nothing until calibrated; "Recalibrate" once the camera or the face is gone.
    static func chip(_ state: LabGazeTileState, lost: Bool) -> String? {
        switch state {
        case .ready: return lost ? "Recalibrate" : "Gaze ready"
        case .failed: return "Recalibrate"
        default: return nil
        }
    }
}

enum LabGazeHealth {
    static let cameraGoneMs = 5000
    static let faceGoneMs = 10_000

    /// A calibrated machine whose camera stopped, or whose face has not been seen for a while. `sinceMs` is when it
    /// became ready, so a fresh calibration is not already lost.
    static func isLost(lastFrameMs: Int?, lastFaceMs: Int?, sinceMs: Int, nowMs: Int) -> Bool {
        nowMs - max(lastFrameMs ?? sinceMs, sinceMs) > cameraGoneMs || nowMs - max(lastFaceMs ?? sinceMs, sinceMs) > faceGoneMs
    }
}

/// `LabGazeRules.smooth`, one sample at a time: a median of the last five, then an exponential average; a gap starts over.
struct LabGazeLiveFilter {
    private var recent: [LabGazeSample] = []
    private var x = 0.0, y = 0.0

    mutating func add(_ s: LabGazeSample) -> LabGazeSample {
        if let last = recent.last, s.t - last.t > 500 { recent = [] }
        recent.append(s)
        if recent.count > 5 { recent.removeFirst() }
        let mx = LabGazeRules.median(recent.map(\.x)), my = LabGazeRules.median(recent.map(\.y))
        if recent.count == 1 { x = mx; y = my } else { x += 0.4 * (mx - x); y += 0.4 * (my - y) }
        return LabGazeSample(t: s.t, x: x.clamped(0, 1), y: y.clamped(0, 1), confidence: s.confidence)
    }
}
