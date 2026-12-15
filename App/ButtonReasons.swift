//
//  ButtonReasons.swift
//  Greenroom
//
//  One rule for every button that can be unavailable: "When a button is disabled and the user tries to press it,
//  the user should be informed what they are missing" (owner, 2026-12-15; DESIGN.md "A faded button says what is
//  missing"). Each function here answers BOTH questions with one value: nil means the button may run, a sentence
//  means it may not and says what to do next. The view (`.unavailable(because:)`) shows the sentence; the action
//  stays guarded by the same function, so the words and the guard cannot disagree.
//
//  Pure: Foundation only (and `MeetingMode`), so the test target compiles this file as it is.
//
import Foundation

enum ButtonReasons {

    // MARK: Start (Home's primary button, the menu bar's Start, Join beside it)

    static let sessionBusy = "A meeting or recording is already up."
    static let sessionStopping = "The last meeting is still wrapping up. Try again in a moment."
    static let noMeetingPicked = "Pick a meeting first: New meeting, your personal room or a scheduled one."
    static let zoomNotReady = "Finish setting up Zoom first."

    /// Why Start cannot begin: a session up or starting, or one still being torn down. nil when nothing is in the way.
    /// `SessionPhase.canStart` is exactly `startBlockReason == nil`.
    static func startBlock(isRunning: Bool, sceneInUse: Bool, isStopping: Bool) -> String? {
        if isStopping { return sessionStopping }
        if isRunning || sceneInUse { return sessionBusy }
        return nil
    }

    /// Home's Start: the phase first, then what the chosen mode still needs. Record and Stage need nothing here
    /// (Start checks the camera and screen permissions itself). A Zoom meeting number has 9 to 11 digits; fewer means no
    /// meeting is picked yet.
    static func start(phaseBlock: String?, mode: MeetingMode, hostingReady: Bool, meetingDigits: Int) -> String? {
        if let phaseBlock { return phaseBlock }
        switch mode {
        case .record, .stage: return nil
        case .create: return hostingReady ? nil : zoomNotReady
        case .join: return meetingDigits >= 9 ? nil : noMeetingPicked
        }
    }

    // MARK: Add a window (Settings > Layouts)

    static let displayFull = "This display is full. Remove or shrink a window first."

    /// "Add a window" under one display's canvas. `others` are the rectangles already on that display. Full means no
    /// spot at the smallest minimum window size, found by the same search that places a new window
    /// (`LayoutGeometry.placeNew`), so the button and the click cannot disagree.
    static func addWindow(others: [UnitRect], display: CGSize, kinds: [LayoutPiece.Kind]) -> String? {
        LayoutGeometry.isFull(avoiding: others, display: display, kinds: kinds) ? displayFull : nil
    }

    // MARK: Forms and sheets

    static func setUpForMe(name: String, email: String) -> String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Add your name first." }
        if !email.contains("@") { return "Add your email first." }
        return nil
    }

    static func youtubeUpload(title: String, madeForKids: Bool?, signedIn: Bool, uploading: Bool) -> String? {
        if uploading { return "The upload is under way." }
        if !signedIn { return "Sign in with Google first." }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give the video a title first." }
        if madeForKids == nil { return "Answer \u{201C}Made for kids\u{201D} first." }
        return nil
    }

    static func postLink(link: String, posting: Bool) -> String? {
        if posting { return "Posting is under way." }
        return link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Paste the link first." : nil
    }

    // MARK: Settings

    /// "Start listening" in the Cues try-it box.
    static func startListening(inMeeting: Bool, ready: Bool, notReady: String?) -> String? {
        if inMeeting { return "Greenroom is already listening in the meeting." }
        if !ready { return (notReady.map { $0 + ". " } ?? "") + "Set it up above first." }
        return nil
    }

    /// Continue on a permission step: the permission must be allowed (Skip sits beside it).
    static func continuePermission(allowed: Bool) -> String? {
        allowed ? nil : "Allow this first, or choose Skip."
    }

    /// A permission button that would reopen or relaunch the app while a meeting is up.
    static func permissionInMeeting(inMeeting: Bool) -> String? {
        inMeeting ? "Leave the meeting first. This would restart Greenroom." : nil
    }
}
