//
//  ShotOutlineRules.swift
//  Greenroom
//
//  One answer to "where is each picture of the shot on air?" (docs/specs/studio-recording.md, R84). The program draws the shot
//  `ShotDesignRules.resolve(shot, sources)` gives, its camera in the shape `CameraShapeRules.slots` gives; the arranger on
//  Home's preview outlines the same boxes through the same two functions, so the box you drag is where the picture is
//  (module: this file; seam: `outlines`; the drawing and the arranger are its two adapters). Foundation only; the tests compile
//  this file as it is.
//
//  Spec: studio-recording R84
//

import Foundation

enum ShotOutlineRules {

    /// One picture box of the shot on air, as it is drawn: `rect` is a fraction of the canvas, top-left origin.
    struct Outline: Equatable {
        /// The design's box id (what an edit changes).
        var id: String
        var role: ShotRole
        var rect: UnitRect
        /// What the program draws in it now (nil before a program is up): says whose picture it is, so a "Sharer's camera"
        /// box that shows your own camera opens your Camera tile (R82.4).
        var source: ProgramSource? = nil
    }

    // MARK: What the drawing and the outlines both ask

    /// R60.4: a box is "over something" when it does not fill the frame and overlaps a box drawn behind it. A Record camera piece
    /// is shaped only over the screen (R61.5), never over the other camera.
    static func isOver(boxAt index: Int, in resolved: ResolvedShot) -> Bool {
        let box = resolved.boxes[index]
        let behind = resolved.boxes[..<index]
            .filter { box.role.isRecordPiece ? $0.role == .share : !$0.role.isOverlay }
            .map { unit($0.rect) }
        return CameraShapeRules.isOver(unit(box.rect), behind: behind)
    }

    /// Whether the box shows your own camera, which is the one picture that takes a shape: a My camera box, or the Sharer's
    /// camera showing yours, or a Record camera piece.
    static func showsOwnCamera(_ box: ResolvedBox) -> Bool {
        guard let first = box.sources.first else { return false }
        if box.role == .myCamera || box.role == .sharer { return first == .ownerCamera }
        if box.role.isRecordPiece { return first == .camera1 || first == .camera2 }
        return false
    }

    /// A program-space rectangle (1920x1080, top-left origin) as a fraction of the canvas.
    static func unit(_ r: CGRect) -> UnitRect {
        let p = DirectorRules.programSize
        return UnitRect(x: r.minX / p.width, y: r.minY / p.height, w: r.width / p.width, h: r.height / p.height)
    }

    // MARK: The outlines

    /// The picture boxes of `shot` as the program draws them with `sources`, back to front. Chat and Reactions are drawn by the
    /// program in their own regions, and the Me fallback is not a box of the design, so neither is here. A camera that wears a
    /// shape is outlined by the shape's slots (their union for two cameras); every other box by its own rectangle.
    /// `cameraCount` is how many pictures the camera draws (two for Two cameras side by side).
    static func outlines(of shot: Shot, sources: DirectorSources, cameraShape: RecordingCameraShape,
                         cameraCount: Int = 1) -> [Outline] {
        let resolved = ShotDesignRules.resolve(shot, sources)
        let program = DirectorRules.programSize
        let canvas = CGRect(origin: .zero, size: program)
        var out: [Outline] = []
        for (index, box) in resolved.boxes.enumerated() where !box.role.isOverlay && !(resolved.fellBackToStage && box.id == "fallback") {
            var rect = box.rect
            if showsOwnCamera(box), cameraShape != .rounded, isOver(boxAt: index, in: resolved) {
                // The same geometry the drawing uses, which is in Core Image space (origin bottom left).
                let ci = CGRect(x: rect.minX, y: program.height - rect.maxY, width: rect.width, height: rect.height)
                let slots = CameraShapeRules.slots(cameraShape, in: ci, canvas: canvas, count: box.role.isRecordPiece ? 1 : cameraCount)
                if let first = slots.first {
                    let all = slots.dropFirst().reduce(first) { $0.union($1) }
                    rect = CGRect(x: all.minX, y: program.height - all.maxY, width: all.width, height: all.height)
                }
            }
            out.append(Outline(id: box.id, role: box.role, rect: unit(rect), source: box.sources.first))
        }
        return out
    }

    /// The design's own picture boxes, for when no program is up to resolve against (nothing is drawn yet, so nothing to match).
    static func outlines(of design: ShotDesign) -> [Outline] {
        design.boxes.filter { !$0.role.isOverlay }.map { Outline(id: $0.id, role: $0.role, rect: $0.clamped.rect) }
    }
}
