//
//  PreviewSecondDisplayRules.swift
//
//  The note Home's preview shows when the layout Start would use now has
//  pieces on a second display, which the picture (one display) cannot show.
//  Pure, so it is tested. The caller passes what `LayoutResolver.resolve`
//  decided, so the note and Start can never disagree.
//
import Foundation

enum PreviewSecondDisplayRules {

    /// `secondPieceIsMeeting`: one entry per piece placed on the second display
    /// (empty for the one-display version). Nil when nothing is on it.
    /// `extraDisplays`: how many displays beyond the main one hold pieces (R56): with more than one, the
    /// note says "other displays" instead of "second display".
    static func note(secondPieceIsMeeting: [Bool], extraDisplays: Int = 1) -> String? {
        guard !secondPieceIsMeeting.isEmpty else { return nil }
        let where_ = extraDisplays > 1 ? "your other displays" : "your second display"
        let more = secondPieceIsMeeting.count - 1
        if secondPieceIsMeeting.contains(true) {
            return more == 0 ? "Meeting window on \(where_)"
                             : "Meeting window and \(more) more on \(where_)"
        }
        return secondPieceIsMeeting.count == 1 ? "1 window on \(where_)"
                                               : "\(secondPieceIsMeeting.count) windows on \(where_)"
    }

    /// From a resolution: what is on the second display.
    static func note(for result: LayoutResolver.Result) -> String? {
        let beyondMain = result.placed.filter { $0.slot != .main }
        return note(secondPieceIsMeeting: beyondMain.map { $0.piece.kind.isMeeting },
                    extraDisplays: Set(beyondMain.compactMap { $0.slot.extraIndex }).count)
    }

    /// The row under the picture: the note (if any) on the left, Show on
    /// screen on the right. Present whenever the layout places windows, since
    /// the button is always where you expect it; absent for a layout with no
    /// pieces (Show on screen has nothing to outline; the camera outline is
    /// not part of Home's action).
    struct Row: Equatable { var note: String? }

    /// The row for the active layout: none when it tiles no windows, that is no pieces, or a layout
    /// (Leave my windows alone) that moves none. The camera is not a piece and never counts.
    static func row(for template: LayoutTemplate?, secondPieceIsMeeting: [Bool], extraDisplays: Int = 1,
                    placedPieceCount: Int? = nil) -> Row? {
        guard let template, template.movesWindows else { return nil }
        // R31.3: what is placed right now counts, not what is saved: pieces on a second display that is
        // not connected place nothing.
        return row(pieceCount: placedPieceCount ?? template.pieceCount, secondPieceIsMeeting: secondPieceIsMeeting,
                   extraDisplays: extraDisplays)
    }

    static func row(pieceCount: Int?, secondPieceIsMeeting: [Bool], extraDisplays: Int = 1) -> Row? {
        guard (pieceCount ?? 0) > 0 else { return nil }
        return Row(note: note(secondPieceIsMeeting: secondPieceIsMeeting, extraDisplays: extraDisplays))
    }
}
