//
//  MeetingArrangeRules.swift
//  Greenroom
//
//  Meeting mode's arranger on the Recording preview (docs/specs/studio-recording.md, R61.8): which scene a drag edits, which
//  of its boxes are handles, and how an edit becomes a new library. The drag itself is `PreviewArranger` (R61.5); the scene
//  is saved to the library and the director is told "library changed" (R65.2), nothing sets the shot. Foundation only.
//  Spec: studio-recording R61.8
//

import Foundation

enum MeetingArrangeRules {

    /// The scene a drag edits, exactly as the program draws it, or nil when there is nothing to edit here (R84: one truth).
    /// - Record mode has its own pieces (R61.5), so nil.
    /// - A program is up: the design of the shot on air, verbatim. It may differ from the library's copy (a corner picked from
    ///   a menu, a cast), and it is the one the picture shows, so it is the one the outlines show and the edit changes.
    /// - No program, scenes on: the starting scene (R38.3). Scenes off: the Share + camera scene (R41.2, R60.8).
    static func editedScene(session: SessionMode, scenesOn: Bool, liveShot: Shot?, startingSceneID: String,
                            library: ShotLibrary) -> ShotDesign? {
        if session == .record { return nil }
        if let live = liveShot { return live.design }
        if !scenesOn { return library.design(ShotBuiltIns.shareCameraID) }
        return StartingScene.design(startingSceneID, library: library)
    }

    /// The scene's picture boxes, back to front, named by their role. Chat and reactions are drawn by the program in their
    /// own regions, so they are not arranged here.
    static func boxes(of design: ShotDesign) -> [ShotBox] { design.boxes.filter { !$0.role.isOverlay } }

    /// The scene with one box moved or resized (clamped to the canvas and the minimum size). Nil when the box is not there.
    static func applying(_ rect: UnitRect, toBox id: String, in design: ShotDesign) -> ShotDesign? {
        guard let at = design.boxes.firstIndex(where: { $0.id == id }) else { return nil }
        var next = design
        next.boxes[at].rect = rect
        next.boxes[at] = next.boxes[at].clamped
        return next
    }

    /// The library after an edit of `scene` (the design on air): the edited scene is saved under its id (a built-in is saved as
    /// its edited copy), so whatever the shot on air carried that the library did not (a menu corner) now lives in the scene and
    /// the override is gone (R84). Unchanged when the drag moved nothing, or the result is what the library already has.
    static func library(_ library: ShotLibrary, afterMoving id: String, to rect: UnitRect, in scene: ShotDesign) -> ShotLibrary {
        guard let edited = applying(rect, toBox: id, in: scene), edited != scene else { return library }
        var next = library
        next.save(edited)
        return next == library ? library : next
    }

    /// R61.10 (owner, 2026-12-14: a drag on the preview had quietly shrunk Me): under the Recording preview, a calm
    /// "Reset <scene>" link while the scene being arranged is a built-in that was edited. Nil for an unedited built-in
    /// and for the owner's own scenes (those are theirs to shape; Settings still resets them).
    static func resetTitle(scene: ShotDesign?, library: ShotLibrary) -> String? {
        guard let scene, library.isEdited(scene.id) else { return nil }
        return "Reset \(scene.name)"
    }
}
