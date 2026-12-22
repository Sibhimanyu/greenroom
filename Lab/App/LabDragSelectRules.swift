//
//  LabDragSelectRules.swift
//
//  Drag-box selection on the Machines grid, as pure values (docs/specs/lab-machines.md, "Select several"): the box between
//  two points, where a drag may start, which cards it touches and what that does to the selection held when it began.
//  Foundation only; tested in Lab/Tests/LabDragSelectRulesTests.swift.
//
import Foundation

enum LabDragSelectRules {
    /// A plain drag replaces the selection, ⇧ adds to it, ⌘ toggles the boxed cards as ⌘-click does one.
    enum Mode: Equatable { case replace, extend, toggle }

    /// ⌘ wins over ⇧.
    static func mode(shift: Bool, command: Bool) -> Mode {
        command ? .toggle : shift ? .extend : .replace
    }

    /// The box between where the drag began and where the pointer is, whichever way it went.
    static func box(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// A drag that begins on a card moves the card, it does not draw a box.
    static func canStart(at point: CGPoint, frames: [String: CGRect], shown: [String]) -> Bool {
        !shown.contains { frames[$0]?.contains(point) == true }
    }

    /// The shown cards the box overlaps. Any overlap counts, a flat box (a straight drag) too; touching an edge does not.
    /// A card the search hides is never picked, whatever frame it left behind.
    static func hits(_ box: CGRect, frames: [String: CGRect], shown: [String]) -> Set<String> {
        Set(shown.filter { id in
            guard let f = frames[id] else { return false }
            return box.minX < f.maxX && box.maxX > f.minX && box.minY < f.maxY && box.maxY > f.minY
        })
    }

    /// `base` is the selection when the drag began, so a box that shrinks gives back what it had taken.
    static func selection(base: Set<String>, hits: Set<String>, mode: Mode) -> Set<String> {
        switch mode {
        case .replace: return hits
        case .extend: return base.union(hits)
        case .toggle: return base.symmetricDifference(hits)
        }
    }
}
