//
//  RecordTileRules.swift
//  Greenroom
//
//  Record mode's ONE Recording tile (docs/specs/studio-recording.md, R58, owner 2026-12-13): the Camera tile and the
//  Recording tile overlapped (with only you in the take, "Share + camera" is just "Me" while you share, and the camera
//  arrangement already decides how your camera looks), so Record mode's dock has one tile for both. Decided here: the
//  tile's words, which scenes the pop-out offers (only a real choice), the Screen tile's words without a meeting, and
//  what happens to an open pop-out when the mode changes. Meeting mode keeps its two tiles.
//  Foundation only (with ShotDesign, StudioPageRules); the tests compile this file as it is.
//

import Foundation

enum RecordTileRules {

    // MARK: Words (R49.4: no meeting words)

    static let label = "Recording"
    static let moreTitle = "More recording settings\u{2026}"
    static let summary = "What the recording shows: your camera, and your screen when you share."
    static let tileHelp = "Recording: how your camera and screen are laid out. Camera and Screen choose what is in it."
    static let sceneSectionTitle = "Starting scene"
    static let openPanelTitle = "Open the Recording panel"
    static let openPanelHelp = "Switch scenes while it records."
    /// R41.2: Scenes switched off; the same words as the Recording panel's note, without its Settings pointer.
    static let studioOffLine = "Scenes are off. The recording follows sharing by itself."

    // MARK: Reset arrangement (R61.4)

    static let resetTitle = "Reset arrangement"
    static let resetHelp = "Puts the camera and screen boxes back where they start."
    /// A quiet row, only when the current combination is not at its starting arrangement.
    static func showsReset(edited: Bool) -> Bool { edited }

    // MARK: The scene choice (R58.2; Meeting mode's words, Record mode has no scenes since R61)

    struct SceneRow: Equatable, Identifiable {
        var id: String
        var title: String
        var symbol: String
        /// A small line after the title ("when you share" on Share + camera).
        var note: String? = nil
    }

    enum SceneSection: Equatable {
        /// Scenes switch off: one line says the recording is Me.
        case studioOff
        /// A take is already recording: the starting scene no longer applies; the Recording panel switches scenes.
        case takeRunning
        /// Me and Share + camera, then the owner's own scenes that make sense with nobody else.
        case choices([SceneRow])
    }

    static let shareNote = "when you share"

    /// R58.2 (revised by the owner's scenes): Me is your camera picture; Share + camera is your screen with your camera in the
    /// corner, and Me until you share. Both are real starting choices in Record mode. Active speaker, Everyone and Side by side
    /// are about other people and stay hidden; so does any scene of yours that needs a meeting (R36.3). An edited built-in
    /// stays when it only uses My camera and My screen.
    static func sceneSection(library: ShotLibrary, studioOn: Bool, takeUp: Bool) -> SceneSection {
        guard studioOn else { return .studioOff }
        if takeUp { return .takeRunning }
        let pinned = [ShotBuiltIns.myStageID, ShotBuiltIns.shareCameraID]
        let own = library.all.filter {
            !pinned.contains($0.id) && (!ShotBuiltIns.isBuiltIn($0.id) || library.isEdited($0.id)) && $0.isForRecordMode
        }
        let me = library.design(ShotBuiltIns.myStageID)?.name ?? "Me"
        let share = library.design(ShotBuiltIns.shareCameraID)?.name ?? "Share + camera"
        return .choices([SceneRow(id: ShotBuiltIns.myStageID, title: me, symbol: "rectangle.inset.filled"),
                         SceneRow(id: ShotBuiltIns.shareCameraID, title: share, symbol: "rectangle.inset.filled.and.person.filled",
                                  note: shareNote)]
                        + own.map { SceneRow(id: $0.id, title: $0.name, symbol: "square.stack") })
    }

    /// The row to check: the saved "starts here" scene, or Me when that one is not offered in Record mode (the
    /// recording does start on Me then: `RecordModeRules`, `StartingLookRules.shot`).
    static func selectedID(startsHere: String, rows: [SceneRow]) -> String {
        rows.contains { $0.id == startsHere } ? startsHere : ShotBuiltIns.myStageID
    }

    // MARK: The dock and the mode switch (R58.4, R58.5)

    /// A pop-out that was open when the mode changed. R77: the Recording pop-out is a different panel in each mode
    /// (Meeting: the starting scene and switches; Record: the layouts), so it closes; the Camera pop-out is the same
    /// in both modes and re-draws in place.
    static func closesRecordPopout(session: SessionMode) -> Bool { true }

    // MARK: The Screen tile in Record mode (R58.3)

    static let screenTitle = "Screen \u{00B7} this recording"
    static let screenSummary = "Your screen in the recording. Off shows just you."
    static let screenDockHelp = "Screen: what the recording shows of your screen."
    static let screenFollowHelp = "When the window goes full screen for a slide show, the recording shows that, and back when it ends."
    static func screenGone(_ name: String) -> String { "\(name) isn\u{2019}t open, so the recording would show your whole screen." }
}

