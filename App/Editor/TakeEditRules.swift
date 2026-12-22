//
//  TakeEditRules.swift
//  Greenroom
//
//  The one edit engine's pure rules (docs/specs/editor-layers.md, "One engine"; studio-recording R64.3). Edit mode composes a take
//  from its layers with the program's own drawing (`TakeComposer`); a person's edits are laid over the recorded layout by
//  `resolve`: the timed edits of the arrangement (`LayerEdit`, recording time): the camera moved (keyframes: from its time until
//  the next move of that camera; a whole-take move is one key at 0), the camera hidden for a stretch, parts of the SCREEN
//  layer blurred, the screen zoomed.
//  The result for one moment is a `TakeEditFrame`: the layout to draw (camera boxes moved or gone) and what happens to the
//  screen picture before it is placed (`ScreenEdits`), so a blur can never touch the camera. Whether each control may be used,
//  and every line the editor says about it, comes from the take's `TakeCapabilities` (`TakeFolder.read`), here, once.
//  Foundation and CoreGraphics only; the tests compile this file as it is.
//

import CoreGraphics
import Foundation

// MARK: What a frame needs after the edits

struct ScreenBlur: Equatable {
    /// Fractions of the canvas as the viewer sees it, top-left origin.
    var region: NormRect
    var strength: Double
    var style: BlurStyle
}

/// What happens to the screen picture before it is placed in its box.
struct ScreenEdits: Equatable {
    /// The part of the screen to show, fractions of the screen picture, top-left origin; nil: the whole screen.
    var zoom: NormRect?
    /// In the order of the list.
    var blurs: [ScreenBlur] = []

    var isEmpty: Bool { zoom == nil && blurs.isEmpty }
}

struct TakeEditFrame: Equatable {
    /// The layout with the arrangement and the timed edits laid over it.
    var layout: ProgramLayoutSnapshot
    var screen: ScreenEdits
    /// R21: a camera cropped to the person it follows: the crop of its own picture now (fractions, top-left), made for the box
    /// shape of the analysis; the drawer adapts it to the box's shape now (`FollowRules.adapted`).
    var cameraCrops: [ComposePiece: FollowBox] = [:]
    /// A person hid a box here: with none left the picture is the bare canvas, not the program's "Me" fallback.
    var hidBoxes = false
}

enum TakeEditRules {
    // MARK: Boxes

    /// A picture box that draws the screen layer.
    static func isScreen(_ box: ProgramLayoutSnapshot.Box) -> Bool { box.sources.contains("ownerScreen") }

    /// A picture box that draws a camera layer (the pieces, "My camera", and "Me" which is the camera filling the frame).
    static func drawsCamera(_ box: ProgramLayoutSnapshot.Box) -> Bool {
        if TakeComposeRules.piece(of: box) != nil { return true }
        if box.role == "myScreen" { return true }
        return box.sources.contains { $0 == "camera1" || $0 == "camera2" || $0 == "ownerCamera" }
    }

    static func screenBox(in layout: ProgramLayoutSnapshot) -> ProgramLayoutSnapshot.Box? { layout.boxes.first(where: isScreen) }

    // MARK: The frame at a time

    /// Nil before the take has any layout.
    static func frame(at t: Double, timeline: ProgramLayoutTimeline, arrangement: TakeArrangement) -> TakeEditFrame? {
        timeline.layout(at: t).map { resolve($0, arrangement: arrangement, at: t) }
    }

    /// The recorded layout of one moment with the timed edits active at `t` laid over it (a later edit of a kind wins over an
    /// earlier one). No edits at all: the layout as recorded.
    static func resolve(_ base: ProgramLayoutSnapshot, arrangement: TakeArrangement, at t: Double) -> TakeEditFrame {
        // The recorded circle or cutout is written on its box first: where a camera sits never changes how it is cut.
        var layout = LayerEditRules.withRecordedShapes(base)
        let active = arrangement.edits.active(at: t)
        guard !active.isEmpty else { return TakeEditFrame(layout: layout, screen: ScreenEdits()) }

        // R148.11: someone else in a box, and people left out of Everyone, as sources: drawing and decoding follow.
        for i in layout.boxes.indices {
            guard let box = SceneBox.of(layout.boxes[i]) else { continue }
            let recorded = layout.boxes[i].sources
            // R148.10: a box stays the box it was whoever is put in it.
            defer { if layout.boxes[i].sources != recorded { layout.boxes[i].target = box.word } }
            if box.holdsOnePerson, let who = active.last(where: { $0.kind == .showInBox && $0.target == box })?.show,
               let source = SceneWho.source(who) {
                layout.boxes[i].sources = [source]
            }
            if box == .everyone, let left = active.last(where: { $0.kind == .leaveOut })?.left {
                let kept = layout.boxes[i].sources.filter { s in SceneWho.word(source: s).map { !left.contains($0) } ?? true }
                if !kept.isEmpty { layout.boxes[i].sources = kept }   // at least one stays
            }
        }

        // A box placed for a stretch: it follows the keyframes; its shape and stacking number are the ones of the change in force.
        var stacking: [SceneBox: Int] = [:]
        var placed: [SceneBox: LayerEdit] = [:]
        for edit in active where edit.kind.isPlacement { placed[edit.target] = edit }
        for (target, edit) in placed {
            let rect = edit.rect(at: t).map {
                TakeComposeRules.clamped(TakeComposeRules.programRect(x: $0.x, y: $0.y, w: $0.width, h: $0.height))
            }
            let shape = edit.shape.flatMap(LayerShape.init(rawValue:))
            layout.boxes = layout.boxes.map { b in
                guard LayerEditRules.layer(of: b) == target else { return b }
                var moved = b
                // Moving never changes how it is cut: the recorded look is fixed on it first.
                if rect != nil, moved.shape == nil { moved.shape = LayerEditRules.standardShape(b).rawValue }
                if let rect { moved.rect = rect }
                if let shape { moved.shape = shape.rawValue }
                return moved
            }
            if let stack = edit.stack { stacking[target] = stack }
        }
        layout.boxes = LayerEditRules.ordered(layout.boxes, explicit: stacking)
        // R148.10: a hidden box is not drawn.
        let hidden = Set(active.filter { $0.kind == .hideBox }.map(\.target))
        var hidBoxes = false
        if !hidden.isEmpty {
            let before = layout.boxes.count
            layout.boxes.removeAll { box in LayerEditRules.layer(of: box).map(hidden.contains) ?? false }
            hidBoxes = layout.boxes.count < before
        }
        // The camera hidden: its boxes are not drawn, the rest of the picture is.
        if active.contains(where: { $0.kind == .hideCamera }) {
            // A meeting's Everyone box holds you among others: you leave it, the box stays.
            layout.boxes = layout.boxes.compactMap { box in
                guard drawsCamera(box) else { return box }
                let others = box.sources.filter { $0 == "share" || TakeMeetingTrack.personID($0) != nil }
                guard !others.isEmpty else { return nil }
                var kept = box
                kept.sources = others
                return kept
            }
        }

        var crops: [ComposePiece: FollowBox] = [:]
        for piece in ComposePiece.cameras {
            if let edit = active.last(where: { $0.kind == .followPerson && $0.target == .piece(piece) }), let track = edit.follow,
               let crop = FollowRules.crop(at: t, in: track.keys) {
                crops[piece] = crop
            }
        }

        var screen = ScreenEdits()
        screen.blurs = active.filter { $0.kind == .blurRegion }.compactMap { edit in
            edit.region.map { ScreenBlur(region: $0, strength: min(1, max(0, edit.strength)), style: edit.style) }
        }
        if let edit = active.last(where: { $0.kind == .screenZoom }), let rect = edit.rect(at: t) {
            screen.zoom = LayerEditMath.zoomRect(rect)
        }
        return TakeEditFrame(layout: layout, screen: screen, cameraCrops: crops, hidBoxes: hidBoxes)
    }

    // MARK: Where a blur lands on the screen picture

    /// A blur region (fractions of the canvas) in the screen picture's own pixels (top-left origin): the part of the region
    /// that lies on the screen as its box draws it (`PictureFitRules.screenWay`: filled, or whole over its own blur), taken
    /// back through the box. Nil when the region misses the screen (over the bars, or outside the box).
    static func screenSourceRect(region: NormRect, box: CGRect, canvas: CGSize, source: CGSize) -> CGRect? {
        guard source.width >= 1, source.height >= 1, box.width > 0, box.height > 0 else { return nil }
        let way = PictureFitRules.screenWay(source: source, box: box.size)
        let fillScale = max(box.width / source.width, box.height / source.height)
        let fitScale = min(box.width / source.width, box.height / source.height)
        let scale = way == .fill ? fillScale : fitScale
        let w = source.width * scale, h = source.height * scale
        let drawn = CGRect(x: box.minX + (box.width - w) / 2, y: box.minY + (box.height - h) / 2, width: w, height: h)
        let visible = drawn.intersection(box)
        let inter = region.rect(in: canvas).intersection(visible)
        guard !inter.isNull, inter.width >= 1, inter.height >= 1 else { return nil }
        return CGRect(x: (inter.minX - drawn.minX) / scale, y: (inter.minY - drawn.minY) / scale,
                      width: inter.width / scale, height: inter.height / scale)
    }

    // MARK: What the controls may do (one truth: the take's capabilities)

    static let noLayersLine = LayerWords.noLayersLine
    static let noCameraReason = "This take has no camera in the picture to hide."
    static let noScreenForHideReason = "This take has no screen, so hiding the camera would leave nothing to show."
    static let noScreenReason = "This take has no screen to blur."

    /// The one line for a take that cannot be edited from its layers; nil when it can. Every message about it (under the
    /// timeline, beside the switch, the refusal of H and Shift-B) is this line.
    static func unavailableLine(_ capabilities: TakeCapabilities) -> String? {
        switch capabilities.availability {
        case .composable: return nil
        case .flatOnly(let line): return line
        case .notProgram: return capabilities.cannotEditLine ?? noLayersLine
        }
    }

    /// "Edit from layers" is on whenever the take can be composed.
    static func defaultsOn(_ capabilities: TakeCapabilities) -> Bool { capabilities.availability.plan != nil }

    static func canHideCamera(_ plan: TakeComposePlan) -> Bool { !plan.movable.isEmpty && plan.needs.contains(.screen) }
    /// Your screen or the one someone else shared (R148).
    static func canBlurScreen(_ plan: TakeComposePlan) -> Bool { plan.needs.contains(.screen) || plan.share != nil }

    /// Why hiding the camera is off for this plan; nil when it works.
    static func hideReason(_ plan: TakeComposePlan) -> String? {
        if plan.movable.isEmpty { return noCameraReason }
        return plan.needs.contains(.screen) ? nil : noScreenForHideReason
    }

    static func blurReason(_ plan: TakeComposePlan) -> String? { canBlurScreen(plan) ? nil : noScreenReason }
}

extension LayerAccess {
    /// The editor's one view of what a take allows, from its capabilities: usable (with the switch) or one line why not.
    init(_ capabilities: TakeCapabilities, on: Bool) {
        if let line = TakeEditRules.unavailableLine(capabilities) { self = .unavailable(line) } else { self = .usable(on: on) }
    }
}
