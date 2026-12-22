//
//  SceneBoxEdits.swift
//  Greenroom
//
//  The timed changes of a box that are not a move (docs/specs/studio-recording.md R148.10, R148.11): hide it, show someone
//  else in it, leave people out of Everyone. Each is a `LayerEdit` with a range on the recording clock, so it is a block on
//  the Camera lane that can be trimmed and deleted like any other. The scopes are the moves' own: "From here on" lasts until
//  the next change of the same kind on the same box, "Whole take" replaces them all. Pure; the tests compile this file.
//

import Foundation

enum SceneBoxEdits {
    /// The change of this kind in force on a box at `t` (a later one in the list wins, as everywhere).
    static func current(_ kind: LayerEditKind, _ box: SceneBox, at t: Double, in set: LayerEditSet) -> LayerEdit? {
        set.edits.last { $0.kind == kind && $0.target == box && $0.isActive(at: t) }
    }

    /// Puts `change` on the box from `t`, or with nil takes what is in force off it (back to the recording). The id is the
    /// new change's; nil when nothing was added. A set that comes back equal means there was nothing to do.
    static func put(_ kind: LayerEditKind, _ box: SceneBox, _ change: ((inout LayerEdit) -> Void)?, at t: Double,
                    scope: CameraMoveScope, in set: LayerEditSet, takeEnd: Double, id: UUID = UUID()) -> (set: LayerEditSet, id: UUID?) {
        let mine = { (e: LayerEdit) in e.kind == kind && e.target == box }
        let merge = CameraChanges.mergeWindow
        var out = set
        var start = t, end = takeEnd, newID = id
        switch scope {
        case .wholeTake:
            if let kept = set.edits.first(where: { mine($0) && $0.start <= 0 }) { newID = kept.id }
            out.edits.removeAll(where: mine)
            start = 0
        case .fromHere:
            if let next = set.edits.filter({ mine($0) && $0.start >= t + merge }).map(\.start).min() { end = next }
            // One begun at the playhead is replaced; one begun earlier stops here.
            if change != nil, let kept = set.edits.first(where: { mine($0) && abs($0.start - t) < merge }) { newID = kept.id }
            out.edits.removeAll { mine($0) && abs($0.start - t) < merge }
            for i in out.edits.indices where mine(out.edits[i]) && out.edits[i].start < t && out.edits[i].end > t {
                out.edits[i].end = t
            }
        }
        guard let change else { return (out, nil) }
        var edit = LayerEdit(id: newID, kind: kind, start: start, end: max(end, start + LayerEditTimes.minLength))
        edit.piece = box == .camera1 ? nil : box.word
        change(&edit)
        out.add(edit)
        return (out, newID)
    }

    /// Show someone else (`SceneWho` word); nil: as recorded.
    static func show(_ who: String?, in box: SceneBox, at t: Double, scope: CameraMoveScope, set: LayerEditSet,
                     takeEnd: Double, id: UUID = UUID()) -> (set: LayerEditSet, id: UUID?) {
        put(.showInBox, box, who.map { word in { $0.show = word } }, at: t, scope: scope, in: set, takeEnd: takeEnd, id: id)
    }

    static func hide(_ hidden: Bool, _ box: SceneBox, at t: Double, scope: CameraMoveScope, set: LayerEditSet,
                     takeEnd: Double, id: UUID = UUID()) -> (set: LayerEditSet, id: UUID?) {
        put(.hideBox, box, hidden ? { _ in } : nil, at: t, scope: scope, in: set, takeEnd: takeEnd, id: id)
    }

    /// Everyone without these people; none: everyone again.
    static func leaveOut(_ who: [String], at t: Double, scope: CameraMoveScope, set: LayerEditSet, takeEnd: Double,
                         id: UUID = UUID()) -> (set: LayerEditSet, id: UUID?) {
        put(.leaveOut, .everyone, who.isEmpty ? nil : { $0.left = who }, at: t, scope: scope, in: set, takeEnd: takeEnd, id: id)
    }
}
