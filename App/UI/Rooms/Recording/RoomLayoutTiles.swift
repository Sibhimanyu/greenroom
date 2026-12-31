//
//  RoomLayoutTiles.swift
//  Greenroom Rooms
//
//  The layouts as tiles, for the Recording panel and Room settings: ready-made ones, then the room's own, what a
//  right click offers on each, and the name field of Rename.
//

import SwiftUI

enum RoomLayoutTiles {
    /// Right click: "Edit a copy" on a ready-made one; the room's own can be changed, copied and deleted.
    static func menu(_ card: RoomRecordingViewRules.Card, own: [RoomOwnLayout], actions: RoomOwnActions,
                     editing: String?, ask: @escaping (RoomLayoutAsk) -> Void, rename: @escaping (String) -> Void) -> [RoomsMenuRow] {
        guard case .own(let id) = card.mode else {
            // What follows the audience screen is that screen\u{2019}s to change.
            if card.mode == .audience { return [] }
            return [RoomsMenuRow(title: RoomRecordingViewRules.editCopy, action: { ask(.copy(card.mode, card.title)) })]
        }
        return ownMenu(id, own: own, actions: actions, editing: editing, ask: ask, rename: rename)
    }

    /// The same for the audience screen\u{2019}s tiles. What follows the recording is the recording\u{2019}s to change.
    static func menu(_ card: RoomAudienceLayouts.Card, lit: Set<RoomAudiencePart>, own: [RoomOwnLayout],
                     actions: RoomOwnActions, editing: String?, ask: @escaping (RoomLayoutAsk) -> Void,
                     rename: @escaping (String) -> Void) -> [RoomsMenuRow] {
        func copy(_ parts: Set<RoomAudiencePart>) -> [RoomsMenuRow] {
            [RoomsMenuRow(title: RoomRecordingViewRules.editCopy, action: { ask(.audience(parts, card.title)) })]
        }
        switch card.layout {
        case .own(let id): return ownMenu(id, own: own, actions: actions, editing: editing, ask: ask, rename: rename)
        case .parts(let parts): return copy(parts)
        case .auto: return copy(lit)
        case .room, .recording: return []
        }
    }

    static func ownMenu(_ id: String, own: [RoomOwnLayout], actions: RoomOwnActions, editing: String?,
                                ask: @escaping (RoomLayoutAsk) -> Void,
                                rename: @escaping (String) -> Void) -> [RoomsMenuRow] {
        guard let layout = own.first(where: { $0.id == id }) else { return [] }
        let free = RoomRecordingViewRules.canRenameOrDelete(id, editing: editing)
        var rows = [RoomsMenuRow(title: RoomLayoutFootPress.ownEdit, action: { ask(.edit(layout)) })]
        if free { rows.append(RoomsMenuRow(title: "Rename", action: { rename(id) })) }
        rows.append(RoomsMenuRow(title: "Duplicate", action: { actions.duplicate(id) }))
        if free {
            rows.append(RoomsMenuRow(title: "Delete", startsGroup: true, destructive: true, action: { actions.delete(id) }))
        }
        return rows
    }

    static func tile(_ card: RoomRecordingViewRules.Card, chosen: Bool, press: @escaping () -> Void) -> RoomsTile {
        var own = false
        if case .own = card.mode { own = true }
        return tile(id: card.id, title: card.title, tiles: card.tiles, own: own, follows: card.mode == .audience,
                    chosen: chosen, press: press)
    }

    static func tile(_ card: RoomAudienceLayouts.Card, chosen: Bool, press: @escaping () -> Void) -> RoomsTile {
        var own = false
        if case .own = card.layout { own = true }
        return tile(id: card.id, title: card.title, tiles: card.tiles, own: own, follows: card.layout == .recording,
                    chosen: chosen, press: press)
    }

    /// `own`: one the user made. `follows`: it is the other side\u{2019}s layout.
    private static func tile(id: String, title: String, tiles: [RoomRecordingViewRules.Tile], own: Bool, follows: Bool,
                             chosen: Bool, press: @escaping () -> Void) -> RoomsTile {
        RoomsTile(id: id, title: title, chosen: chosen, spoken: own ? "\(title), your own layout" : nil,
                  drawing: AnyView(RoomsLayoutDrawing(tiles: tiles).overlay(alignment: .bottomTrailing) {
                      if own { RoomOwnMark() } else if follows { RoomOwnMark(icon: "link") }
                  }), press: press)
    }

    /// The drawing of what is recorded, for "Same as recording". Nil: your view, or nothing drawn for it.
    static func recordingDrawing(_ mode: RoomRecordingMode?, own: [RoomOwnLayout]) -> [RoomRecordingViewRules.Tile]? {
        guard let mode, mode != .audience else { return nil }
        let ready = RoomRecordingViewRules.cards(screen: true) + RoomRecordingViewRules.soloCards()
        return (ready + own.map { RoomRecordingViewRules.card($0) }).first { $0.mode == mode }?.tiles
    }
}

/// On a layout the user made: a small pencil at the drawing\u{2019}s corner.
struct RoomOwnMark: View {
    var icon = "pencil"

    var body: some View {
        Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(Brand.onAct)
            .frame(width: 20, height: 20)
            .background(Brand.act, in: Circle())
            .overlay { Circle().strokeBorder(Brand.surface, lineWidth: 1.5) }
            .padding(RoomsSpace.x1)
            .accessibilityHidden(true)
    }
}

/// Under the tiles, and plainly a button: as bare words it read as the name of the tile above it.
struct RoomMakeYourOwn: View {
    let press: () -> Void

    var body: some View { QuietButton(RoomOwnRules.make, icon: "plus", size: .small, action: press) }
}

/// Rename, in place under the tiles: Return or leaving keeps it, Escape leaves it as it was.
struct RoomLayoutNameField: View {
    let layout: RoomOwnLayout
    let save: (String) -> Void
    let done: () -> Void
    @State private var name = ""
    @State private var finished = false
    @FocusState private var typing: Bool

    var body: some View {
        TextField("Layout name", text: $name)
            .textFieldStyle(.plain)
            .font(.rooms(.body, .semibold))
            .focused($typing)
            .onSubmit { finish(keep: true) }
            .onExitCommand { finish(keep: false) }
            .onChange(of: typing) { _, on in if !on { finish(keep: true) } }
            .accessibilityLabel("Layout name")
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
            .onAppear {
                name = layout.name
                typing = true
            }
    }

    private func finish(keep: Bool) {
        guard !finished else { return }
        finished = true
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if keep && !typed.isEmpty && typed != layout.name { save(typed) }
        done()
    }
}
