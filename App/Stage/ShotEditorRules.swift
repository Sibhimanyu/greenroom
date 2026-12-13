//
//  ShotEditorRules.swift
//  Greenroom
//
//  The pure rules of the shot editor in Settings > Studio > Shots (docs/specs/studio-recording.md, R33): adding,
//  removing and reordering boxes, the snapping of a drag (to the canvas edges and centre and to the other boxes'
//  edges and centres), which inspector controls a role has, what a card says about its shot, and the draft that
//  Save commits. The views only draw what this returns. Foundation only (with `ShotDesign`); the tests compile this file as it is.
//

import CoreGraphics
import Foundation

/// The eight resize handles of a box (the workspace editor's, `LayoutGeometry.Handle`).
enum ShotHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
    var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
    var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
    var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
}

enum ShotEditorRules {

    // MARK: Adding, removing, reordering (R33.7)

    /// A first size for a new box, in canvas units. The canvas is 16:9, so equal width and height is a 16:9 box.
    static func defaultSize(for role: ShotRole) -> (w: Double, h: Double) {
        switch role {
        case .camera1, .activeSpeaker, .secondSpeaker, .sharer, .camera2: return (0.4, 0.4)
        case .share, .myScreen: return (0.7, 0.7)
        case .everyoneGrid: return (0.9, 0.9)
        case .chat: return (0.3, 0.5)
        case .reactions: return (0.2, 0.4)
        }
    }

    /// The first box is centred; each later one steps down and right so a new box never hides exactly under another.
    static func defaultRect(for role: ShotRole, existing: Int) -> UnitRect {
        let size = defaultSize(for: role)
        let step = 0.04 * Double(existing % 6)
        return ShotBox(role: role, rect: UnitRect(x: (1 - size.w) / 2 + step, y: (1 - size.h) / 2 + step, w: size.w, h: size.h)).clamped.rect
    }

    /// A new box of `role` on top of the others.
    static func adding(_ role: ShotRole, to design: ShotDesign) -> (design: ShotDesign, boxID: String) {
        var d = design
        let box = ShotBox(role: role, rect: defaultRect(for: role, existing: design.boxes.count))
        d.boxes.append(box)
        return (d, box.id)
    }

    static func removing(_ boxID: String, from design: ShotDesign) -> ShotDesign {
        var d = design
        d.boxes.removeAll { $0.id == boxID }
        return d
    }

    enum ZMove: Equatable { case forward, back, toFront, toBack }

    static func canMove(_ move: ZMove, _ boxID: String, in design: ShotDesign) -> Bool {
        guard let i = design.boxes.firstIndex(where: { $0.id == boxID }) else { return false }
        switch move {
        case .forward, .toFront: return i < design.boxes.count - 1
        case .back, .toBack: return i > 0
        }
    }

    /// Later boxes draw over earlier ones, so "forward" moves the box later in the list.
    static func reordering(_ boxID: String, _ move: ZMove, in design: ShotDesign) -> ShotDesign {
        guard canMove(move, boxID, in: design), let i = design.boxes.firstIndex(where: { $0.id == boxID }) else { return design }
        var d = design
        let box = d.boxes.remove(at: i)
        let target: Int
        switch move {
        case .forward: target = i + 1
        case .back: target = i - 1
        case .toFront: target = d.boxes.count
        case .toBack: target = 0
        }
        d.boxes.insert(box, at: target)
        return d
    }

    /// The box to select after `boxID` is deleted: the one that was just below it, else the one above, else none.
    static func selectionAfterRemoving(_ boxID: String, from design: ShotDesign) -> String? {
        guard let i = design.boxes.firstIndex(where: { $0.id == boxID }) else { return nil }
        let rest = design.boxes.filter { $0.id != boxID }
        guard !rest.isEmpty else { return nil }
        return rest[max(0, min(i - 1, rest.count - 1))].id
    }

    // MARK: Snapping a drag (R33.7)

    struct Snap: Equatable {
        var rect: UnitRect
        /// Lines the drag stuck to: the editor draws a guide on each.
        var guidesX: [Double] = []
        var guidesY: [Double] = []
    }

    /// The canvas's edges and centre, then every other box's edges and centre.
    static func stickyLines(_ neighbours: [UnitRect], horizontal: Bool) -> [Double] {
        var lines: [Double] = [0, 0.5, 1]
        for n in neighbours { lines += horizontal ? [n.x, n.midX, n.maxX] : [n.y, n.midY, n.maxY] }
        return lines
    }

    private static func nearest(_ value: Double, in lines: [Double]) -> (line: Double, delta: Double)? {
        lines.map { (line: $0, delta: $0 - value) }.min { abs($0.delta) < abs($1.delta) }
    }

    /// One axis of a move: whichever of the box's left (top), middle and right (bottom) is nearest a sticky line
    /// within `threshold` wins. With none, the box moves freely.
    private static func snapAxis(start: Double, length: Double, sticky: [Double], threshold: Double) -> (start: Double, guide: Double?) {
        var best: (delta: Double, line: Double)?
        for edge in [start, start + length / 2, start + length] {
            if let n = nearest(edge, in: sticky), abs(n.delta) <= threshold, best == nil || abs(n.delta) < abs(best!.delta) {
                best = (n.delta, n.line)
            }
        }
        var s = start + (best?.delta ?? 0)
        s = min(max(s, 0), max(0, 1 - length))
        return (s, best?.line)
    }

    /// A drag of the whole box to where the pointer would put its top-left corner (`origin`, unsnapped).
    static func snapMove(_ rect: UnitRect, toOrigin origin: CGPoint, neighbours: [UnitRect], threshold: Double) -> Snap {
        let x = snapAxis(start: Double(origin.x), length: rect.w, sticky: stickyLines(neighbours, horizontal: true), threshold: threshold)
        let y = snapAxis(start: Double(origin.y), length: rect.h, sticky: stickyLines(neighbours, horizontal: false), threshold: threshold)
        var out = Snap(rect: UnitRect(x: x.start, y: y.start, w: rect.w, h: rect.h))
        if let g = x.guide { out.guidesX = [g] }
        if let g = y.guide { out.guidesY = [g] }
        return out
    }

    /// A drag of one handle by `delta` (unit space): each moving edge sticks to a line within `threshold`, the box
    /// never gets smaller than `ShotBox.minimum` or leaves the canvas.
    static func snapResize(_ start: UnitRect, handle: ShotHandle, delta: CGPoint, neighbours: [UnitRect],
                           threshold: Double) -> Snap {
        var left = start.x, right = start.maxX, top = start.y, bottom = start.maxY
        var out = Snap(rect: start)
        let stickyX = stickyLines(neighbours, horizontal: true), stickyY = stickyLines(neighbours, horizontal: false)
        func edge(_ value: Double, _ sticky: [Double], _ guides: inout [Double]) -> Double {
            let v = min(max(value, 0), 1)
            if let n = nearest(v, in: sticky), abs(n.delta) <= threshold { guides.append(n.line); return n.line }
            return v
        }
        if handle.movesLeft { left = edge(start.x + Double(delta.x), stickyX, &out.guidesX) }
        if handle.movesRight { right = edge(start.maxX + Double(delta.x), stickyX, &out.guidesX) }
        if handle.movesTop { top = edge(start.y + Double(delta.y), stickyY, &out.guidesY) }
        if handle.movesBottom { bottom = edge(start.maxY + Double(delta.y), stickyY, &out.guidesY) }
        let m = ShotBox.minimum
        if handle.movesLeft { left = min(left, right - m) }
        if handle.movesRight { right = max(right, left + m) }
        if handle.movesTop { top = min(top, bottom - m) }
        if handle.movesBottom { bottom = max(bottom, top + m) }
        left = max(left, 0); top = max(top, 0); right = min(right, 1); bottom = min(bottom, 1)
        out.rect = UnitRect(x: left, y: top, w: right - left, h: bottom - top)
        return out
    }

    /// Arrow-key nudge of one step (a fiftieth of the canvas; ten times that with Shift), kept on the canvas.
    static func nudged(_ rect: UnitRect, dx: Int, dy: Int, big: Bool) -> UnitRect {
        let step = (big ? 10.0 : 1.0) / 50
        return UnitRect(x: min(max(rect.x + Double(dx) * step, 0), 1 - rect.w),
                        y: min(max(rect.y + Double(dy) * step, 0), 1 - rect.h), w: rect.w, h: rect.h)
    }

    // MARK: The inspector (R33.7)

    /// Rounding and border: any picture box. Not Chat or Reactions (they are not pictures).
    static func showsLook(_ role: ShotRole) -> Bool { !role.isOverlay }
    /// Fill or fit: a single picture. Everyone's grid cells are fixed 16:9 and Chat / Reactions are not pictures.
    static func showsFit(_ role: ShotRole) -> Bool { !role.isOverlay && role != .everyoneGrid }
    /// R40.1: Follow the speaker is an option of a second-camera box only.
    static func showsFollowSpeaker(_ role: ShotRole) -> Bool { role == .camera2 }
    static let followSpeakerTitle = "Follow the speaker"
    static let followSpeakerCaption = "Crops this picture to the person on stage and follows them as they move."
    /// The name chip: a box that shows a person.
    static func showsNameChip(_ role: ShotRole) -> Bool {
        switch role {
        case .camera1, .activeSpeaker, .secondSpeaker, .sharer, .everyoneGrid: return true
        default: return false
        }
    }
    /// The colour swatches fold away while the background is the blurred share (never greyed).
    static func showsColours(_ background: ShotBackground) -> Bool { background.kind == .colour }

    static func roundingPercent(_ radius: Double) -> Int { Int((min(max(radius, 0), 1) * 100).rounded()) }

    // MARK: Cards (R33.5)

    static let liveCaption = "Live on the recording"
    static let editedCaption = "Edited"

    /// The words under a card: "Live on the recording" wins; then "Edited" for a built-in with an edited copy.
    /// R36.2: a shot of camera boxes only can be the meeting camera: its card says "For the meeting", or "Meeting
    /// camera" while it is the one chosen (`meetingCameraID`).
    static let forMeetingCaption = "For the meeting"
    static let meetingCameraCaption = "Meeting camera"

    static func caption(_ id: String, library: ShotLibrary, live: Shot, meetingCameraID: String = "") -> String? {
        if ShotLibrary.isLive(id, live: live) { return liveCaption }
        var parts: [String] = []
        if library.design(id)?.isForMeeting == true { parts.append(id == meetingCameraID ? meetingCameraCaption : forMeetingCaption) }
        if library.isEdited(id) { parts.append(editedCaption) }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    /// The line under the shot keys: a built-in's key is fixed; a custom shot numbers after them in saved order, up to 9.
    static func keyLine(for id: String, library: ShotLibrary) -> String {
        if let pinned = ShotBuiltIns.pinned.firstIndex(of: id) { return "Key \(pinned + 1)" }
        if let at = library.panelDesigns.firstIndex(where: { $0.id == id }) {
            let key = ShotBuiltIns.pinned.count + 1 + at
            return key <= keyCount ? "Key \(key) in the Studio panel, after the standing looks" : "Click only: past key 9"
        }
        return "Appears in the Studio panel once saved"
    }

    /// The keys 1 to 9 (`ShotTileRules.keyCount`).
    static let keyCount = 9

    static let notSavedLine = "Not saved yet. The Studio panel and the recording use the saved look."

    // MARK: The draft (Save commits it)

    struct Session: Equatable {
        /// The saved design, nil for a shot not yet saved.
        var original: ShotDesign?
        var draft: ShotDesign

        init(editing design: ShotDesign) { original = design; draft = design }
        init(new design: ShotDesign) { original = nil; draft = design }

        var isNew: Bool { original == nil }
        var isDirty: Bool { original != draft }
        var canSave: Bool { draft.canSave && (isDirty || isNew) }
    }

    /// A new, empty custom shot (no box yet: Save is off and the hint shows).
    static func newDraft(existingNames: [String]) -> ShotDesign {
        var name = "New look", n = 2
        while existingNames.contains(name) { name = "New look \(n)"; n += 1 }
        return ShotDesign(name: name)
    }
}
