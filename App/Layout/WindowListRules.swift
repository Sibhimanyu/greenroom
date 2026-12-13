//
//  WindowListRules.swift
//  Greenroom
//
//  The window list of "Add a window" (layouts-builder R51, owner 2026-12-13): the Recording panel
//  as a window a workspace places, Spotlight person no longer offered, and what becomes of a
//  saved Spotlight. Foundation only; in GreenroomTests.
//
import Foundation

enum WindowListRules {
    static let recordingPanelTitle = "Recording panel"
    static let recordingPanelBlurb = "What is recorded, the scenes, Cut"
    /// The Home Recording tile's symbol (HomeTilePanelRules, tab "studio").
    static let recordingPanelSymbol = "film"

    /// The panel opens as a window of its own only when it is not already up in the Meeting window's
    /// side column or popped out: never a second copy (side-panels R5).
    static func opensAsOwnWindow(sideOpen: Bool, poppedOpen: Bool) -> Bool { !sideOpen && !poppedOpen }
}

extension LayoutTemplate {
    /// R51.3: a saved Spotlight person becomes the Active speaker (same rectangle, same Starts hidden,
    /// same id), unless the version already holds an Active speaker or a Speaker + strip (it would be
    /// a second one: the rules allow one each). That piece stays a Spotlight, so no window is lost;
    /// it is only never offered again. Both displays count as one version.
    func retiringSpotlight() -> LayoutTemplate {
        var copy = self
        var taken = Set(allPieces.compactMap { $0.kind.view }).intersection([.activeSpeaker, .speakerStrip])
        func migrated(_ pieces: [LayoutPiece]) -> [LayoutPiece] {
            pieces.map { piece in
                guard case let .view(.spotlight, hidden) = piece.kind, taken.isEmpty else { return piece }
                taken.insert(.activeSpeaker)
                var out = piece
                out.kind = .view(.activeSpeaker, startsHidden: hidden)
                return out
            }
        }
        copy.oneDisplay = migrated(oneDisplay)
        if var two = copy.twoDisplays {
            two.second = migrated(two.second)
            copy.twoDisplays = two
        }
        return copy
    }
}
