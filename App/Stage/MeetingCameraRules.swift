//
//  MeetingCameraRules.swift
//  Greenroom
//
//  The meeting camera (docs/specs/studio-recording.md, R36.2; GLOSSARY.md "meeting camera"): what Zoom gets as
//  the owner's video. Either Camera 1 alone (the default, exactly the plain camera of R29.1) or a camera-only
//  ARRANGEMENT: a shot design whose boxes are only camera roles (Camera 1, Camera 2), drawn by the camera-only
//  channel at a small size. Never the screen (that is the separate Zoom share, R29.2). This file is the pure
//  part: which designs qualify, what the saved choice counts as right now, the fall back to Camera 1 alone and
//  the words for it, and when a frame is drawn as the arrangement. Foundation and CoreGraphics only; the tests
//  compile this file as it is.
//

import CoreGraphics
import Foundation

enum MeetingCameraRules {
    /// R36.2: the arrangement is drawn at 1280 x 720 (two cameras at 1080p cost far more and Zoom sends 720p or less);
    /// `scale` is that size over the program's 1920 x 1080, which is what `ShotDrawing` takes.
    static let size = CGSize(width: 1280, height: 720)
    static var scale: CGFloat { size.width / DirectorRules.programSize.width }

    /// Camera 2's picture counts as gone after this long without a frame (R34.4 uses the same number).
    static let staleAfter: TimeInterval = 1.5

    enum Reason: Equatable {
        /// The saved arrangement was deleted or edited so it is no longer camera-only.
        case designGone
        /// The arrangement needs Camera 2 and it is None, unplugged, or taken by Camera 1.
        case camera2Off
    }

    enum Plan: Equatable {
        case camera1Alone
        case arrangement(ShotDesign)

        var design: ShotDesign? { if case .arrangement(let d) = self { return d } else { return nil } }
    }

    struct Resolved: Equatable {
        var plan: Plan
        /// Why it is Camera 1 alone though an arrangement was chosen; nil when nothing was chosen or it works.
        var fallback: Reason?
    }

    /// R36.2: the designs that can be the meeting camera: camera boxes only, in library order.
    static func eligible(_ library: ShotLibrary) -> [ShotDesign] { library.all.filter(\.isForMeeting) }

    static func usesCamera2(_ design: ShotDesign) -> Bool { design.boxes.contains { $0.role == .camera2 } }

    /// R36.2: the saved choice as it counts right now. Empty is Camera 1 alone, the default.
    static func resolve(saved: String, library: ShotLibrary, camera2Available: Bool) -> Resolved {
        guard !saved.isEmpty else { return Resolved(plan: .camera1Alone, fallback: nil) }
        guard let design = library.design(saved), design.isForMeeting else { return Resolved(plan: .camera1Alone, fallback: .designGone) }
        if usesCamera2(design), !camera2Available { return Resolved(plan: .camera1Alone, fallback: .camera2Off) }
        return Resolved(plan: .arrangement(design), fallback: nil)
    }

    /// R36.2: the Meeting camera row (Settings, Home's pop-out) shows with a Camera 2 to arrange, or while an
    /// arrangement is chosen (so it can be changed back). One camera only: hidden, never greyed.
    static func showsRow(camera2Chosen: Bool, saved: String) -> Bool { camera2Chosen || !saved.isEmpty }

    /// R36.2: the one line when the meeting camera falls back to Camera 1 alone. Plain words; nil when nothing to say.
    static func sentence(_ reason: Reason?) -> String? {
        switch reason {
        case .none: return nil
        case .camera2Off: return "The second camera is off, so everyone sees your main camera alone."
        case .designGone: return "That scene is gone, so everyone sees your main camera alone."
        }
    }

    /// R36.2: a notice only when the fall back is new (a different reason than before), never every refresh.
    static func notice(old: Reason?, new: Reason?) -> String? { old == new ? nil : sentence(new) }

    /// R36.2: the arrangement is drawn only while every camera it names has a picture: Camera 2 needs a frame seen
    /// within `staleAfter`. Otherwise the picture is Camera 1 alone (`camera2Age` nil: no frame yet).
    static func drawsArrangement(_ design: ShotDesign, camera2Age: TimeInterval?) -> Bool {
        guard usesCamera2(design) else { return true }
        guard let age = camera2Age else { return false }
        return age <= staleAfter
    }

    /// R36.2: Camera 2 has to be open for the meeting while the arrangement uses it.
    static func needsCamera2(_ plan: Plan) -> Bool { plan.design.map(usesCamera2) ?? false }

    /// The Meeting camera picker's choices: Camera 1 alone, then each eligible design. A saved id that no longer
    /// qualifies is shown by the caller as "not available".
    static let aloneTitle = "Main camera"
    /// R38.7: Home's compact row.
    static let rowTitle = "The meeting sees"
    static let caption = "What everyone in the meeting sees as your video: your main camera, or a scene made of cameras only. Your screen is still shared separately."
}
