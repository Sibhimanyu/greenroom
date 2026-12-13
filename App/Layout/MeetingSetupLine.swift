//
//  MeetingSetupLine.swift
//  Greenroom
//
//  The words that say where a camera, share or camera-piece value lives (docs/specs/meeting-setup.md
//  R3.2, R4.3). Pure: Foundation only, compiled by the test target as it is.
//
//  Home's one quiet line under a control's summary. The saved values are app-wide, not a workspace's
//  (layouts-builder R50), so no line names a workspace:
//   - no meeting up:                 "Saved"
//   - meeting up, a change in effect: "For this meeting"
//   - meeting up, nothing changed:   "From your saved choice" (a change would be for this meeting only)
//   - a Record session, a change in effect: "For this recording" (the same rule, in the session's own word)
//  The last one is shown rather than nothing so the panel keeps one height when the first pick
//  arrives, and so the person is told, before they pick, that the pick will not be saved.
//
import Foundation

enum MeetingSetupLine {

    static let keepTitle = "Keep"
    static let resetTitle = "Reset"

    static func home(sessionUp: Bool, forThisMeeting: Bool, recording: Bool = false) -> String {
        if sessionUp, forThisMeeting { return recording ? "For this recording" : "For this meeting" }
        return sessionUp ? "From your saved choice" : "Saved"
    }
}
