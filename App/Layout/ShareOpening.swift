//
//  ShareOpening.swift
//  Greenroom
//
//  Each Greenroom window a workspace places opens hidden from, or shown to, everyone (owner, 2026-12-15:
//  "in a window's settings in the workspace editor, say whether it opens hidden or shown"). It is the
//  saved choice behind the little eye in the window's title bar, in the window's own words:
//  "Opens shown to everyone" / "Opens hidden from everyone", apart from "Starts hidden on my screen".
//
//  `LayoutPiece.opensHiddenFromShare` is nil when the owner never chose: the kind's default then
//  (the Meeting window, Chat and views open shown; the Recording panel opens hidden). It is a new key:
//  the old `showsToEveryone` is not reused. It applies while a whole display is shared (the capture has
//  no exception list for anything else); `Visibility.everyoneSees` reads it.
//
//  A live click on a window's eye changes only that window, never the workspace. The saved value reaches
//  windows that are already open only at Start and when the owner chooses a workspace; Snap Back, the
//  Meeting hiding and showing, and a display change leave every eye alone (`pushesToOpenWindows`). A window
//  closed and opened again in the same session keeps the eye the owner clicked (`EyeMemory`).
//
//  Pure: Foundation only.
//
import Foundation

enum ShareOpening {

    /// The kind's own answer when the owner never chose.
    static func defaultOpensHidden(_ kind: LayoutPiece.Kind) -> Bool {
        switch kind {
        case .recordingPanel: return true
        case .meeting, .chat, .view, .app, .roomScreen: return false
        }
    }

    /// Which kinds carry the control: Greenroom's own windows that have an eye. Other apps, the Greenroom
    /// Browser (always in a whole-display share) and the Projector (never in it) do not.
    static func offersControl(_ kind: LayoutPiece.Kind) -> Bool {
        switch kind {
        case .meeting, .chat, .view, .recordingPanel: return true
        case .app, .roomScreen: return false
        }
    }

    /// What the piece says: its own choice, else the kind's default.
    static func opensHidden(_ piece: LayoutPiece) -> Bool {
        piece.opensHiddenFromShare ?? defaultOpensHidden(piece.kind)
    }

    /// The piece after the owner chose. A choice that equals the kind's default is stored as no choice,
    /// so a workspace file stays small and follows a changed default. Kinds without the control are untouched.
    static func setting(_ piece: LayoutPiece, opensHidden: Bool) -> LayoutPiece {
        guard offersControl(piece.kind) else { return piece }
        var p = piece
        p.opensHiddenFromShare = opensHidden == defaultOpensHidden(piece.kind) ? nil : opensHidden
        return p
    }

    // MARK: Words

    static let shownWords = "Opens shown to everyone"
    static let hiddenWords = "Opens hidden from everyone"
    static let tooltip = "Applies while you share a whole display. Click the eye in the window itself to change it for now."

    /// The settings row in the window's bar: a switch, on = shown to everyone.
    static let rowTitle = "Shown to everyone"
    static let rowCaption = "While you share a whole display, this window opens in the share. Off keeps it out."
    static let hiddenCaption = "Hidden"

    /// How a window's tile is drawn on the canvas. One rule for every tile: the same fill and border, solid
    /// when the window opens shown, translucent with an eye.slash when it opens hidden from everyone.
    /// Kinds without the control (other apps, the Browser, the Projector) are always solid.
    enum TileStyle: Equatable { case solid, translucent }

    static func tileStyle(_ piece: LayoutPiece) -> TileStyle {
        offersControl(piece.kind) && opensHidden(piece) ? .translucent : .solid
    }

    /// The tile's fill opacity under that style (the border and the fill colour never vary).
    static func tileFillOpacity(_ style: TileStyle) -> Double { style == .solid ? 1 : 0.35 }

    static func words(opensHidden: Bool) -> String { opensHidden ? hiddenWords : shownWords }

    // MARK: When the saved value reaches an open window

    /// Does this pass push the saved value onto windows that are already open? Only Start and choosing a
    /// workspace. Snap Back moves windows and leaves the eyes alone; so do hide and show, a display change,
    /// a late window and the one-second loop. A window that opens later takes the saved value as it opens.
    static func pushesToOpenWindows(_ trigger: PlacementTrigger) -> Bool {
        trigger == .start || trigger == .switchedLayout
    }

    // MARK: The eye the owner clicked

    enum Window: Hashable {
        case meeting, chat, recordingPanel
        case view(String)
    }

    /// The eyes the owner clicked in this session, so a window closed and opened again (a shortcut pressed
    /// twice) comes back as it was left. A window whose eye was never clicked follows `saved`. Forgotten when
    /// the saved values are pushed (`pushesToOpenWindows`) and when the session ends.
    struct EyeMemory: Equatable {
        private var clicked: [Window: Bool] = [:]

        mutating func click(_ window: Window, shown: Bool) { clicked[window] = shown }
        mutating func forget() { clicked = [:] }
        func opensShown(_ window: Window, saved: Bool) -> Bool { clicked[window] ?? saved }
    }
}
