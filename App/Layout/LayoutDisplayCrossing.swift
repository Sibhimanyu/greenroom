//
//  LayoutDisplayCrossing.swift
//  Greenroom
//
//  Pure rules of a workspace's two-display version, Foundation only so the
//  tests compile them: moving a piece from one display's canvas to the other
//  (drag, or Option-arrow), and the canvas keys. Which display the meeting
//  sees is not a workspace matter (layouts-builder R50): it is the Screen choice.
//
import CoreGraphics
import Foundation

/// Why a piece could not cross to the other display. `message` is the short
/// reason the target canvas shows.
enum LayoutPieceMoveRefusal: Error, Equatable {
    case notFound, needsTwoDisplays, sameDisplay, roomScreenOnSecondOnly, noRoom

    var message: String {
        switch self {
        case .notFound: return "That piece is not in this workspace."
        case .needsTwoDisplays: return "Add a second display first."
        case .sameDisplay: return "It is already on that display."
        case .roomScreenOnSecondOnly: return "The audience screen can only sit on a display that is not the main one."
        case .noRoom: return "No room there. Make some space first."
        }
    }
}

extension LayoutTemplate {

    /// Where `id` would land on display `to` if dropped with its middle at `pointer`
    /// (0...1 of that display), or why not. It keeps its size in points where the
    /// other display's grid allows (never below its minimum, never past the
    /// display), snaps to the grid and, if the spot is taken, goes to the largest
    /// free space under the pointer. A Meeting that fills its display stops filling
    /// and gets the size of a new Meeting.
    func placementForMove(_ id: UUID, from: LayoutSlot, to: LayoutSlot, at pointer: CGPoint,
                          fromDisplay: CGSize, toDisplay: CGSize,
                          snapThreshold: Double = 0) -> Result<UnitRect, LayoutPieceMoveRefusal> {
        guard !extraDisplays.isEmpty else { return .failure(.needsTwoDisplays) }
        guard from != to else { return .failure(.sameDisplay) }
        guard slots.contains(from), slots.contains(to) else { return .failure(.notFound) }
        guard let piece = pieces(for: from).first(where: { $0.id == id }) else { return .failure(.notFound) }
        if piece.kind.isRoomScreen {
            guard to != .main else { return .failure(.roomScreenOnSecondOnly) }
        }
        let cell = LayoutGeometry.cell
        let minimum = LayoutGeometry.minimumCells(for: piece.kind, display: toDisplay)
        var cols: Int, rows: Int
        if case .meeting(true, _) = piece.kind {
            let wanted = LayoutGeometry.defaultCells(for: piece.kind)
            cols = wanted.cols; rows = wanted.rows
        } else {
            cols = Int((piece.rect.w * Double(fromDisplay.width) / (max(toDisplay.width, 1) / Double(LayoutGeometry.divisions))).rounded())
            rows = Int((piece.rect.h * Double(fromDisplay.height) / (max(toDisplay.height, 1) / Double(LayoutGeometry.divisions))).rounded())
        }
        cols = min(max(cols, minimum.cols), LayoutGeometry.divisions)
        rows = min(max(rows, minimum.rows), LayoutGeometry.divisions)
        let w = Double(cols) * cell, h = Double(rows) * cell
        let origin = CGPoint(x: min(max(Double(pointer.x) - w / 2, 0), 1 - w),
                             y: min(max(Double(pointer.y) - h / 2, 0), 1 - h))
        let others = pieces(for: to).map(\.rect)
        let snapped = LayoutGeometry.snapMove(UnitRect(x: 0, y: 0, w: w, h: h), toOrigin: origin,
                                              neighbours: others, threshold: snapThreshold).rect
        // The grid, so a drop never leaves an off-grid rectangle behind.
        let onGrid = UnitRect(x: min(max(LayoutGeometry.gridLine(nearest: snapped.x), 0), 1 - w),
                              y: min(max(LayoutGeometry.gridLine(nearest: snapped.y), 0), 1 - h), w: w, h: h)
        let rect = snapThreshold > 0 && !LayoutGeometry.hasOverlap(snapped, with: others) ? snapped : onGrid
        let minUnit = LayoutGeometry.minimumUnitSize(for: piece.kind, display: toDisplay)
        guard let landed = LayoutGeometry.resolveDrop(rect, pointer: pointer, others: others, minimum: minUnit) else {
            return .failure(.noRoom)
        }
        return .success(landed)
    }

    /// The template with `id` moved to the other display, or why not. The piece keeps
    /// its id and settings; only its place (and a Meeting's "fills the display") change.
    func movingPiece(_ id: UUID, from: LayoutSlot, to: LayoutSlot, at pointer: CGPoint,
                     fromDisplay: CGSize, toDisplay: CGSize,
                     snapThreshold: Double = 0) -> Result<LayoutTemplate, LayoutPieceMoveRefusal> {
        placementForMove(id, from: from, to: to, at: pointer, fromDisplay: fromDisplay, toDisplay: toDisplay,
                         snapThreshold: snapThreshold).map { rect in
            var out = self
            var source = out.pieces(for: from)
            guard let i = source.firstIndex(where: { $0.id == id }) else { return self }
            var piece = source.remove(at: i)
            piece.rect = rect
            if case let .meeting(true, hidden) = piece.kind { piece.kind = .meeting(fillsDisplay: false, startsHidden: hidden) }
            out.setPieces(source, for: from)
            out.setPieces(out.pieces(for: to) + [piece], for: to)
            return out
        }
    }

    /// An extra arrangement has pieces: the layout does something beyond the main display.
    var usesSecondDisplay: Bool { extraDisplays.contains { !$0.pieces.isEmpty } }

    /// How many displays the layout puts something on, main included (R51): main always counts; an
    /// extra display counts when it holds a piece. Home says "Using N displays" from this.
    var usedDisplayCount: Int { 1 + extraDisplays.filter { !$0.pieces.isEmpty }.count }

    /// The same, counting only the extra displays that are connected right now (`LayoutResolver.connectedExtras`).
    func usedDisplayCount(connectedExtras: Set<Int>) -> Int {
        1 + extraDisplays.indices.filter { connectedExtras.contains($0) && !extraDisplays[$0].pieces.isEmpty }.count
    }
}

// MARK: - Canvas keys

enum LayoutKey: Equatable { case delete, deleteForward, left, right, up, down, tab, escape }

enum LayoutKeyAction: Equatable {
    case remove, deselect, sendToDisplay(step: Int), ignore, cancelDrag
    case nudge(cols: Int, rows: Int)
    case grow(cols: Int, rows: Int)
    case cycle(backwards: Bool)
}

/// What each key does on a layout canvas (the hint row: "Arrows move it, Shift-arrows resize it,
/// Option-arrows send it to the display beside it, Delete removes it").
enum LayoutKeyRules {
    static func action(for key: LayoutKey, shift: Bool, option: Bool,
                       hasSelection: Bool, hasOtherDisplay: Bool,
                       isDragging: Bool = false) -> LayoutKeyAction {
        switch key {
        case .tab: return .cycle(backwards: shift)
        case .escape: return isDragging ? .cancelDrag : (hasSelection ? .deselect : .ignore)
        case .delete, .deleteForward: return hasSelection ? .remove : .ignore
        case .left, .right, .up, .down:
            guard hasSelection else { return .ignore }
            if option, hasOtherDisplay, key == .left || key == .right { return .sendToDisplay(step: key == .left ? -1 : 1) }
            let dx = key == .left ? -1 : (key == .right ? 1 : 0)
            let dy = key == .up ? -1 : (key == .down ? 1 : 0)
            return shift ? .grow(cols: dx, rows: dy) : .nudge(cols: dx, rows: dy)
        }
    }

    /// Reading order: top to bottom, then left to right, so Tab walks a canvas the way the eye does.
    static func readingOrder(_ pieces: [LayoutPiece]) -> [UUID] {
        pieces.sorted { ($0.rect.y, $0.rect.x) < ($1.rect.y, $1.rect.x) }.map(\.id)
    }

    /// Where Tab (or Shift-Tab) goes from `current` along `order`. nil means let go,
    /// so the keyboard moves on to the next canvas and is never trapped.
    static func cycleTarget(order: [UUID], current: UUID?, backwards: Bool) -> UUID? {
        guard !order.isEmpty else { return nil }
        guard let current, let at = order.firstIndex(of: current) else {
            return backwards ? order.last : order.first
        }
        let next = at + (backwards ? -1 : 1)
        return order.indices.contains(next) ? order[next] : nil
    }

    enum Removal: Equatable {
        case piece(UUID)
        case nothing
    }

    static func removal(selection: UUID?) -> Removal {
        selection.map(Removal.piece) ?? .nothing
    }
}
