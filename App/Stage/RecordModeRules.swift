//
//  RecordModeRules.swift
//  Greenroom
//
//  The recording Studio in Record mode (docs/specs/studio-recording.md, R36.3): a take with no meeting still
//  records the program, so the starting shot, the switcher panel and the shots apply. What differs without a
//  meeting is decided here: which starting shots mean something (nobody else is there), which shots the panel
//  offers (only roles that exist with no meeting), that the chat and reactions overlays are hidden, what the
//  panel leaves out (Auto, the chat section, the gear), and which preview Home's Record view shows.
//  Foundation only (with StudioStartRules, ShotDesign, OverlayRules); the tests compile this file as it is.
//

import Foundation

enum RecordModeRules {

    /// R36.3: overlays are for a meeting's chat and reactions; a Record take has neither, so none is drawn.
    static func overlays(_ saved: OverlaySettings, mode: SessionMode) -> OverlaySettings {
        guard mode.takesTheRecordPath else { return saved }
        var off = saved
        off.chatOn = false
        off.reactionsChosen = false
        off.available = false   // R133: a Chat box shows nothing either
        return off
    }

    /// R36.3: whether a design is offered as a shot: with no meeting only designs whose pictures are all roles that exist
    /// with no meeting (My stage, Camera 1, Camera 2).
    static func offers(_ design: ShotDesign, mode: SessionMode) -> Bool { mode == .meeting || design.isForRecordMode }

    /// R36.3: the panel's labels for the owner's own tiles in a Record take: the camera is Camera 1.
    static let cameraLabel = "Main camera"
    static let cameraAndScreenLabel = "Screen + main camera"

    // MARK: What the panel shows

    /// The chat and reactions section ("On the recording") and its toolbar count: a meeting thing.
    static func showsOnTheRecording(mode: SessionMode) -> Bool { mode == .meeting }
    /// Auto follows the active speaker: nobody else speaks in a Record take.
    static func showsAuto(mode: SessionMode) -> Bool { mode == .meeting }
    /// The gear holds the chat and reactions switches and the speaker fades: both are meeting things.
    static func showsGear(mode: SessionMode) -> Bool { mode == .meeting }
}
