//
//  LabTesterScreen.swift
//
//  What the control room can ask of a tester's screen, beyond marks (docs/specs/lab-ux.md "On the tester's screen",
//  PROTOCOL.md 6.9 and 6.10). The screens reach these through the connection they already hold:
//
//      (connection as? LabIdentifying)?.identify(testerLabel: tile.label)
//      (connection as? LabGazeSkipReporting)?.onGazeSkipped = { id in ... "<tester> skipped calibration" ... }
//
//  They live in Net as small protocols (not requirements of `LabAgentConnection`, which is outside Net) so a stand-in
//  connection in a test is not forced to implement them. `LabRealAgent` implements both.
//
import Foundation

/// Identify: the device shows its own name and the tester's label on its screen for 3 seconds (R-UX4).
protocol LabIdentifying: AnyObject {
    func identify(testerLabel: String)
}

/// The device tells the control room that the tester skipped the gaze calibration (pressed Esc).
protocol LabGazeSkipReporting: AnyObject {
    /// Called with the calibration id that `LabHostCommand.gazeCalibrate` carried.
    var onGazeSkipped: ((_ calibrationID: String) -> Void)? { get set }
}

extension LabRealAgent: LabIdentifying, LabGazeSkipReporting {}

/// What to send for a gaze calibration on the redesigned tester screen: the helper's own order (the centre, the four corners,
/// then the four edge middles, each 8 % in from the edge) and the time to wait for its answer, which now includes the 3 s intro card.
/// The helper shows the points it is sent in the order it gets them, so the control room should send `points`.
enum LabGazePlan {
    static let points: [UnitPoint] = GazeRules.standardPoints
    static let dwellMs = 1500

    /// How long the host waits for `gaze.calibrated`: intro, lead-in, the dots, and some slack.
    static func timeoutSeconds(points count: Int = points.count, dwellMs: Int = dwellMs) -> Double {
        Double(GazeRules.introMs + GazeRules.leadInMs + count * dwellMs) / 1000 + 5
    }
}
