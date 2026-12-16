//
//  CameraPictureRules.swift
//  Greenroom
//
//  Your camera is ONE picture (docs/specs/studio-recording.md, R49; GLOSSARY.md "camera picture"). The camera
//  settings build it: which camera, two cameras (side by side, or the second one small in a corner), or
//  auto-switch, and the look (background, removal, mirror). Zoom gets exactly that picture; every scene shows it
//  in its single "My camera" box. Scenes are only for the recording and are never sent to the meeting. This file
//  is the pure part: the arrangement, what the saved choice counts as right now, the words by mode, and the
//  migration from the old "meeting camera" scene. Foundation only (with UnitRect); the tests compile it as it is.
//

import Foundation

/// R49.1: how two cameras sit in the one picture.
enum CameraArrangement: String, CaseIterable, Equatable, Identifiable {
    case sideBySide, corner

    var id: String { rawValue }

    var title: String { self == .sideBySide ? "Side by side" : "In the corner" }

    var symbol: String { self == .sideBySide ? "rectangle.split.2x1" : "pip" }

    /// Where the two cameras go on the 16:9 picture, in unit coordinates (top-left origin).
    var rects: (first: UnitRect, second: UnitRect) {
        switch self {
        case .sideBySide:
            // R85: two 16:9 boxes centred on the Ink, like the Record default and the Everyone grid.
            let two = ShotStandard.row(count: 2)
            return (two[0], two[1])
        case .corner:
            // R71: the one corner camera place (`ShotStandard.cornerCamera`).
            return (UnitRect(x: 0, y: 0, w: 1, h: 1), ShotStandard.cornerCamera)
        }
    }

    /// The small camera in a corner gets the standard rounded, thinly framed look.
    var secondIsFramed: Bool { self == .corner }

    /// R85: side by side the boxes sit inside the canvas, so both are framed (R71.2); in the corner the first fills the canvas.
    var firstIsFramed: Bool { self == .sideBySide }
}

enum CameraPictureRules {

    /// Why the picture is One camera though Two was chosen.
    enum Fallback: Equatable {
        /// The second camera is None, unplugged, or has no picture.
        case secondCameraOff
    }

    /// R49.1: what Zoom gets and what "My camera" draws.
    enum Plan: Equatable {
        case one
        case two(CameraArrangement)
        /// The faced camera (CameraDirector); the picture is one camera at a time.
        case auto

        var arrangement: CameraArrangement? { if case .two(let a) = self { return a } else { return nil } }
    }

    struct Resolved: Equatable {
        var plan: Plan
        var fallback: Fallback?
    }

    /// R49.1: the saved mode as it counts now. Two with no usable second camera is One (with one line).
    static func resolve(mode: CameraMode, arrangement: CameraArrangement?, secondAvailable: Bool) -> Resolved {
        switch mode {
        case .one: return Resolved(plan: .one, fallback: nil)
        case .auto: return Resolved(plan: .auto, fallback: nil)
        case .two:
            guard secondAvailable else { return Resolved(plan: .one, fallback: .secondCameraOff) }
            return Resolved(plan: .two(arrangement ?? .sideBySide), fallback: nil)
        }
    }

    /// The saved arrangement string ("" is not Two); an unknown string counts as Side by side.
    static func arrangement(saved: String) -> CameraArrangement? {
        saved.isEmpty ? nil : (CameraArrangement(rawValue: saved) ?? .sideBySide)
    }

    // MARK: Migration (R49.1)

    /// R49.1: the old meeting camera was a shot design id. The built-in "Two cameras" becomes Two, Side by side;
    /// anything else (Camera 1 alone, a second-camera scene, a custom design) becomes One. The new setting wins
    /// when it is already saved.
    static func migratedArrangement(saved: String, oldMeetingCameraID: String) -> String {
        if !saved.isEmpty { return saved }
        return oldMeetingCameraID == "meAndCamera2" ? CameraArrangement.sideBySide.rawValue : ""
    }

    // MARK: Words (R49.4)

    /// R49.4: the line under the mode choice. In a meeting it says what the meeting sees; in Record mode (no
    /// meeting) it says what the camera shows. `off` is the camera switched off (R45.8).
    /// R49.4: the Camera pop-out's one-line summary. Record mode has no meeting.
    static func panelSummary(session: SessionMode) -> String {
        switch session {
        case .record: return "Your camera for the recording."
        case .stage: return "Your camera on the stage."
        case .meeting: return "Your camera for the meeting and the recording."
        }
    }

    /// R61.2: Two cameras in Record mode.
    static let twoBoxesCaption = "The recording shows two camera boxes. Drag them on the preview."

    /// Stage words: the stage and its audience, never "the recording".
    static let stageTwoBoxesCaption = "The stage shows two camera boxes. Drag them on the preview."

    static func caption(mode: CameraMode, arrangement: CameraArrangement?, session: SessionMode) -> String {
        let lead: String
        switch session {
        case .record: lead = "The recording shows "
        case .stage: lead = "The stage shows "
        case .meeting: lead = "The meeting sees "
        }
        // R61: in Record mode (and on the stage) the two cameras are two boxes that are arranged on the preview.
        if session.takesTheRecordPath, mode == .two { return session == .stage ? stageTwoBoxesCaption : twoBoxesCaption }
        switch mode {
        case .one: return lead + "this camera."
        case .two:
            switch arrangement ?? .sideBySide {
            case .sideBySide: return lead + "both, side by side."
            case .corner: return lead + "both, one in the corner."
            }
        case .auto: return lead + "the camera you\u{2019}re facing."
        }
    }

    /// R49.1: the one line when Two falls back to One.
    static func sentence(_ fallback: Fallback?) -> String? {
        switch fallback {
        case .none: return nil
        case .secondCameraOff: return "The second camera isn\u{2019}t available, so the picture is your first camera alone."
        }
    }

    /// A notice only when the fall back is new, never every refresh.
    static func notice(old: Fallback?, new: Fallback?) -> String? { old == new ? nil : sentence(new) }

    /// R49.1: the second camera has to be open while the picture is Two.
    static func needsSecondCamera(_ plan: Plan) -> Bool { plan.arrangement != nil }

    /// R49.1: the second camera's picture counts as gone after this long without a frame (R34.4).
    static let staleAfter: TimeInterval = 1.5

    /// R49.1: Two is drawn only while the second camera has a fresh frame; otherwise it is One.
    static func drawsTwo(secondAge: TimeInterval?) -> Bool {
        guard let age = secondAge else { return false }
        return age <= staleAfter
    }

    // MARK: What to draw (R57.2)

    /// R57.2: what the camera picture draws, given which cameras have a fresh picture. Never black: with no picture at all it is
    /// the calm "no camera" card (R54.3).
    enum Pane: Equatable {
        case both(CameraArrangement)
        case firstOnly
        /// The first camera has no picture (a phone that is open but silent): the second fills the picture alone (R49.1).
        case secondOnly
        case noCamera
    }

    /// `arrangement` is nil for One (or Auto-switch, which the Stage already cuts into one camera).
    static func pane(arrangement: CameraArrangement?, firstHasPicture: Bool, secondHasPicture: Bool) -> Pane {
        guard let arrangement else { return firstHasPicture ? .firstOnly : .noCamera }
        switch (firstHasPicture, secondHasPicture) {
        case (true, true): return .both(arrangement)
        case (true, false): return .firstOnly
        case (false, true): return .secondOnly
        case (false, false): return .noCamera
        }
    }

    /// R57.2: Home's live preview (the Stage's own picture, which films the first camera only) shows the calm card instead of
    /// black once the first camera has been silent this long. A camera's first picture takes a moment, so it is not at once.
    static let silentCardAfter: TimeInterval = 2.5
    static func previewShowsCard(firstCameraPicture: Bool?, silentFor: TimeInterval) -> Bool {
        firstCameraPicture == false && silentFor >= silentCardAfter
    }

    static func previewCardNote(cameraName: String?) -> String {
        cameraName.map { "No picture from \($0) yet." } ?? "No picture from the camera yet."
    }

    // MARK: A usable picture (R83)

    /// R83.1: the biggest channel value that still counts as black (a Continuity Camera that is open but not sending gives
    /// pure black frames, which are fresh by the clock yet show nothing).
    static let blackLevel: UInt8 = 8

    /// R83.1: every sample (a sparse grid of the frame's brightest channel) is at or under `blackLevel`. A dark room has noise
    /// above it, so it is a picture; nothing to read counts as black.
    static func looksBlack(samples: [UInt8]) -> Bool { samples.allSatisfy { $0 <= blackLevel } }

    /// R83.1: a camera has a picture to draw only with a frame that is fresh (`staleAfter`) and not all black. Otherwise its box
    /// shows the calm card, never black (R13.2, R57.2).
    static func hasUsablePicture(age: TimeInterval?, looksBlack: Bool) -> Bool {
        guard let age, !looksBlack else { return false }
        return age <= staleAfter
    }

    /// R83.2: the second camera's card: the camera's own name (a phone's), else "Camera 2", and the one note under it.
    static func secondCardName(_ cameraName: String?) -> String {
        let trimmed = cameraName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Camera 2" : trimmed
    }
    static let cardNote = "Not sending a picture"

    /// The size of the picture Zoom gets when it is two cameras (R36.2 kept: 1280 x 720, Zoom sends 720p or less).
    static let meetingSize = CGSize(width: 1280, height: 720)
}
