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

    /// The scene a drag edits, as the library has it, or nil when there is nothing to edit here.
    /// - Record mode has its own pieces (R61.5), so nil.
    /// - Scenes off: the Share + camera scene (R41.2, R60.8).
    /// - A program is up: the scene on air (a cast shot edits the scene it is cast from, R73).
    /// - No program: the starting scene (R38.3).
    static func editedScene(session: SessionMode, scenesOn: Bool, liveShot: Shot?, startingSceneID: String,
                            library: ShotLibrary) -> ShotDesign? {
        if session == .record { return nil }
        if !scenesOn { return library.design(ShotBuiltIns.shareCameraID) }
        if let live = liveShot { return library.design(live.design.id) ?? live.design }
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

    /// The library after an edit: the scene saved (a built-in is saved as its edited copy), unchanged when nothing moved.
    static func library(_ library: ShotLibrary, afterMoving id: String, to rect: UnitRect, inSceneID sceneID: String) -> ShotLibrary {
        guard let scene = library.design(sceneID), let edited = applying(rect, toBox: id, in: scene), edited != scene else { return library }
        var next = library
        next.save(edited)
        return next
    }

    /// R61.10 (owner, 2026-12-14: a drag on the preview had quietly shrunk Me): under the Recording preview, a calm
    /// "Reset <scene>" link while the scene being arranged is a built-in that was edited. Nil for an unedited built-in
    /// and for the owner's own scenes (those are theirs to shape; Settings still resets them).
    static func resetTitle(scene: ShotDesign?, library: ShotLibrary) -> String? {
        guard let scene, library.isEdited(scene.id) else { return nil }
        return "Reset \(scene.name)"
    }
}
