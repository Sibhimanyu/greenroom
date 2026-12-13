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

    /// R36.3: the starting shots that mean something with nobody else in the take: My stage, and Share + camera.
    /// Active speaker and Everyone are about other people.
    static let startingShots: [StartingShot] = [.myStage, .shareAndCamera]

    /// R36.3: the saved starting shot as it applies to a Record take. A shot about other people is My stage.
    static func startingShot(_ saved: StartingShot, recordMode: Bool) -> StartingShot {
        guard recordMode else { return saved }
        return startingShots.contains(saved) ? saved : .myStage
    }

    /// R36.3: overlays are for a meeting's chat and reactions; a Record take has neither, so none is drawn.
    static func overlays(_ saved: OverlaySettings, recordMode: Bool) -> OverlaySettings {
        guard recordMode else { return saved }
        var off = saved
        off.chatOn = false
        off.reactionsChosen = false
        return off
    }

    /// R36.3: whether a design is offered as a shot: with no meeting only designs whose pictures are all roles that exist
    /// with no meeting (My stage, Camera 1, Camera 2).
    static func offers(_ design: ShotDesign, recordMode: Bool) -> Bool { !recordMode || design.isForRecordMode }

    /// R36.3: the panel's labels for the owner's own tiles in a Record take: the camera is Camera 1.
    static let cameraLabel = "Main camera"
    static let cameraAndScreenLabel = "Screen + main camera"

    // MARK: What the panel shows

    /// The chat and reactions section ("On the recording") and its toolbar count: a meeting thing.
    static func showsOnTheRecording(recordMode: Bool) -> Bool { !recordMode }
    /// Auto follows the active speaker: nobody else speaks in a Record take.
    static func showsAuto(recordMode: Bool) -> Bool { !recordMode }
    /// The gear holds chat moderation and the speaker fades: both are meeting things.
    static func showsGear(recordMode: Bool) -> Bool { !recordMode }

    /// R36.3: the Studio can be opened once the Record take's picture is up (the program exists); before that Home's
    /// Studio tile sets the starting shot.
    enum StudioTile: Equatable { case openPanel, startingShotPanel }
    static func studioTile(pictureUp: Bool) -> StudioTile { pictureUp ? .openPanel : .startingShotPanel }

    /// The words of Home's Record-mode Studio tile.
    static let tileLabel = "Recording"
    static let tileHelp = "How the recording looks: where it starts now, the scenes to cut between while it records."
    static let startingShotCaption = "The scene the recording starts on. Cut to another in the Recording panel while it records."
}
