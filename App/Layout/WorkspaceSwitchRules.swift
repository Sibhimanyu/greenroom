//
//  WorkspaceSwitchRules.swift
//  Greenroom
//
//  The "Arrange my windows" switch on Home's Workspace pop-out (studio-recording R26). Off is the built-in
//  Leave my windows alone being active: it stays the model, but it is never shown as a tile where a person
//  picks a workspace. Turning the switch on goes back to the last real workspace (remembered like share
//  remembers its last kind), else the first saved one, else the editor opens so one can be made.
//
//  Pure (Foundation only), compiled by the test target as it is.
//
import Foundation

enum WorkspaceSwitchRules {
    // Spec: studio-recording R26.1
    static let switchTitle = "Arrange my windows"
    static let switchHelp = "Off: Greenroom leaves your windows where they are. On: Start puts them where the workspace says."
    /// The dock tile's value and the pop-out's header value while off. Three letters, so it never truncates.
    static let offValue = "Off"
    static let offSymbol = "rectangle.split.2x1.slash"
    static let onSymbol = "rectangle.split.2x1"
    /// R26.5: what Settings says under the cards while the switch is off.
    static let offCaption = "Off: Greenroom won't move any windows at start."

    /// A template that arranges windows: any but Leave my windows alone.
    static func isOn(_ template: LayoutTemplate?) -> Bool { template.map { $0.starter != LayoutLibrary.leaveAlone } ?? false }
    static func isOn(_ library: LayoutLibrary) -> Bool { isOn(library.active) }

    /// What a person can pick: every workspace but Leave my windows alone, in the library's order.
    static func pickable(_ library: LayoutLibrary) -> [LayoutTemplate] {
        library.templates.filter { $0.starter != LayoutLibrary.leaveAlone }
    }

    /// The dock tile: a slashed icon and "Off" while off, else the workspace's name.
    static func dockSymbol(on: Bool) -> String { on ? onSymbol : offSymbol }
    static func dockValue(name: String, on: Bool) -> String { on ? name : offValue }

    enum TurnOn: Equatable {
        case select(UUID)
        /// No workspace exists: the switch stays off and Settings opens on the strip, which has "New workspace".
        case openEditor
    }

    /// What turning the switch on does (R26.2): the remembered workspace if it still exists, else the first one
    /// saved, else open the editor.
    static func turnOn(_ library: LayoutLibrary) -> TurnOn {
        let real = pickable(library)
        if let id = library.lastRealID, real.contains(where: { $0.id == id }) { return .select(id) }
        if let first = real.first { return .select(first.id) }
        return .openEditor
    }

    /// Turning the switch off (R26.1): remembers the workspace that was on, then Leave my windows alone is active.
    static func turnedOff(_ library: LayoutLibrary) -> LayoutLibrary {
        var out = library
        if let a = out.active, a.starter != LayoutLibrary.leaveAlone { out.lastRealID = a.id }
        out.select(nil)
        return out
    }

    /// The library after the switch is turned on; `nil` when there is nothing to select (open the editor).
    static func turnedOn(_ library: LayoutLibrary) -> LayoutLibrary? {
        guard case .select(let id) = turnOn(library) else { return nil }
        var out = library
        out.select(id)
        return out
    }

    // MARK: Settings (R26.7)

    /// Turning the switch on in Settings: the remembered or first workspace, else a new blank one, selected. Home
    /// opens Settings instead, so this is the same "New workspace" flow.
    static func turnedOnOrNew(_ library: LayoutLibrary) -> LayoutLibrary {
        if let on = turnedOn(library) { return on }
        var out = library
        out.select(out.addBlank())
        return out
    }

    /// The editor under the strip is open only while the switch is on (dependents fold away, never grey).
    static func showsEditor(on: Bool) -> Bool { on }

    /// The one line under the switch while a meeting runs, saying why it cannot be used.
    static func settingsSwitchNote(locked: Bool) -> String? { locked ? LayoutPanelRules.lockedNote : nil }

    // MARK: The pop-out

    // Spec: studio-recording R46.1, R46.2
    enum Section: Hashable { case workspaces, locked, offCaption, actions }

    /// R46.1: no switch row; the tiles are always there and the selected one is "on". The actions fold away with
    /// nothing selected; a running meeting keeps the workspace it started with (R26.4), so the tiles are disabled
    /// and the note says why (it stands in for the off caption).
    static func sections(on: Bool, locked: Bool, activePieceCount: Int?, hasApps: Bool) -> [Section] {
        var out: [Section] = [.workspaces]
        if locked { out.append(.locked) } else if !on { out.append(.offCaption) }
        if on, (activePieceCount ?? 0) > 0 || hasApps { out.append(.actions) }
        return out
    }

    enum Tap: Equatable { case select(UUID), turnOff, nothing }

    /// What tapping a workspace tile does: the selected one again turns the arranging off; any other is chosen
    /// (and so turns it on). Nothing while a meeting runs.
    static func tapped(_ id: UUID, on: Bool, activeID: UUID?, locked: Bool) -> Tap {
        guard !locked else { return .nothing }
        return on && activeID == id ? .turnOff : .select(id)
    }

    /// The line under the tiles while off: what off means, and how to turn on.
    static func offCaption(hasWorkspaces: Bool) -> String {
        "Greenroom won't move any windows. " + (hasWorkspaces ? "Pick a workspace to use one." : "Edit workspaces to make one.")
    }

    /// The tile's tooltip; the selected one says how to turn off.
    static func tileHelp(name: String, selected: Bool) -> String {
        selected ? "\(name). Click again to turn off" : name
    }

    /// The one line under the title: what the tile does. What off means is the caption under the tiles (R46.2).
    static func summary(on: Bool) -> String { "Where Start puts the meeting, the chat and your apps." }

    /// The tiles can be used when no meeting runs.
    static func tilesEnabled(locked: Bool) -> Bool { !locked }
    /// Why the tiles are faded, in plain words: `tilesEnabled` is `tilesReason == nil`.
    static func tilesReason(locked: Bool) -> String? {
        locked ? "A meeting runs the workspace it started with. Pick the next one after it ends." : nil
    }
    /// Settings' switch (R26.7): same rule.
    static func switchEnabled(locked: Bool) -> Bool { !locked }
}
