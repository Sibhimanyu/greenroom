//
//  SidePanelSurfaceRules.swift
//  Greenroom
//
//  What a Meeting side panel's surface is, in every place it can be hosted (DESIGN.md 2026-12-14). Pure:
//  Foundation only, so the test target compiles it as it is.
//
//  A panel (Chat, Participants, Studio, Notes) is content, so it paints no background of its own and is
//  never glass. What is behind it is the window's backdrop and nothing else: the frost while only you see
//  the window, a solid sheet while the class does (ShareVisibility.backdrop, WindowFrost). That one
//  backdrop is the same in the Meeting window's column, a popped-out window and the Bar's floating
//  window, so a panel never looks different because of where it opened. (Before this, Chat laid
//  its own #1A1A1A slab on the frost in the meeting form, and the floating Chat and Participants windows
//  each set their own appearance and solid colour.)
//
import Foundation

/// Where a Meeting side panel is drawn.
enum SidePanelHost: Equatable, CaseIterable {
    /// The Meeting window's right column.
    case sideColumn
    /// A window of its own, popped out of the column (PoppedPanels).
    case poppedOut
    /// The Bar's floating window (ChatWindowController, PeoplePopOutController).
    case floating
}

enum SidePanelSurfaceRules {

    /// A panel never fills its own background. The host window's backdrop is what shows through.
    static func paintsOwnBackground(in host: SidePanelHost) -> Bool { false }

    /// Dark in every host: the meeting windows are dark whatever the system is, and the panels' white-on-
    /// translucent fills and text are written for it.
    static func isDark(in host: SidePanelHost) -> Bool { true }

    /// The window's backdrop behind the panel. Decided by who sees the window and nothing about the host.
    static func backdrop(in host: SidePanelHost, classSees: Bool) -> WindowBackdrop {
        ShareVisibility(marked: classSees).backdrop
    }

    /// The panel's inner controls (search field, message box, buttons) are white at low opacity so they
    /// read on the frost and on the solid sheet alike; never an opaque grey. Range, as alpha.
    static let controlFillOpacity: ClosedRange<Double> = 0.06...0.16
}
