//
//  RoomLayoutTiles.swift
//  Greenroom Rooms
//
//  The layouts as choices (`RoomsLayoutButtons` draws them), for the Recording panel and Room settings: ready-made ones, then the room's own, what a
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
        var rows = [RoomsMenuRow(title: RoomLayoutEditRow.own, action: { ask(.edit(layout)) })]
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
                  drawing: AnyView(RoomsLayoutDrawing(tiles: tiles)), press: press, own: own, follows: follows)
    }

    /// The drawing of what is recorded, for "Same as recording". Nil: your view, or nothing drawn for it.
    static func recordingDrawing(_ mode: RoomRecordingMode?, own: [RoomOwnLayout]) -> [RoomRecordingViewRules.Tile]? {
        guard let mode, mode != .audience else { return nil }
        let ready = RoomRecordingViewRules.readyCards()
        return (ready + own.map { RoomRecordingViewRules.card($0) }).first { $0.mode == mode }?.tiles
    }
}

extension RoomLayoutTiles {
    /// "Make your own", the last button in the grid of layouts.
    static func make(_ press: @escaping () -> Void) -> RoomsTile {
        let plus = ZStack {
            Brand.quietDeep
            Image(systemName: "plus").font(.system(size: 11, weight: .bold))
        }
        var tile = RoomsTile(id: RoomOwnRules.make, title: RoomOwnRules.make, drawing: AnyView(plus), press: press)
        tile.make = true
        return tile
    }
}

/// "Reactions", under it the emoji that are shown, which is a button that opens the list, and the switch. One row,
/// wherever reactions are switched on.
struct RoomReactionsRow: View {
    let isOn: Bool
    let shown: RoomShownReactions
    var detail = ""
    let toggle: () -> Void
    /// The open room\u{2019}s Reactions panel. Nil: the list is a menu here, and `choose` keeps it.
    var open: (() -> Void)? = nil
    var choose: (RoomShownReactions) -> Void = { _ in }

    @Environment(\.roomsOnCard) private var onCard

    var body: some View {
        HStack(spacing: RoomsSpace.x3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(RoomSetupRules.reactions).font(.rooms(.body, .semibold)).accessibilityHidden(true)
                list
            }
            Spacer(minLength: 0)
            Button(action: toggle) {
                RoomsSwitchKnob(isOn: isOn).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(RoomSetupRules.reactions)
            .accessibilityValue(isOn ? "on" : "off")
            .accessibilityHint(detail)
            .accessibilityAddTraits(.isToggle)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, RoomsSpace.x2)
        .background(onCard ? Brand.surface : Brand.quiet,
                    in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
    }

    @ViewBuilder private var list: some View {
        Group {
            if let open {
                Button(action: open) { emoji }.buttonStyle(.plain)
            } else {
                RoomsMenuButton(name: RoomShownReactions.chooseWords, rows: rows) { emoji }
            }
        }
        .accessibilityLabel(RoomShownReactions.chooseWords)
        .accessibilityValue(shown.line)
    }

    private var emoji: some View {
        HStack(spacing: RoomsSpace.x1) {
            Text(shown.line).font(.rooms(.small)).lineLimit(1).truncationMode(.tail)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Brand.muted)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private func rows() -> [RoomsMenuRow] {
        let now = shown
        var everything = RoomsMenuRow(title: "Everything", action: {
            var next = now
            next.everything.toggle()
            choose(next)
        })
        everything.id = "everything"
        everything.isOn = now.everything
        guard !now.everything else { return [everything] }
        let others = RoomShownReactions.picker.filter { !now.has($0) }
        return [everything] + (now.list + others).enumerated().map { index, one in
            var row = RoomsMenuRow(title: one, action: { choose(now.with(one, !now.has(one))) })
            row.id = one
            row.isOn = now.has(one)
            row.startsGroup = index == 0
            return row
        }
    }
}

/// Rename, in place under the layouts: Return or leaving keeps it, Escape leaves it as it was.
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
