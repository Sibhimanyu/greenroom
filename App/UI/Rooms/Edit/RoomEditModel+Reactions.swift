//
//  RoomEditModel+Reactions.swift
//  Greenroom Rooms
//
//  Day 28: the editor's "Reactions" switch. A take's rising reactions are not in its file (`RoomTakeReactions`):
//  all of them or none, and which emoji of them, for the whole video, undone like any other change. Removing one
//  alone is not offered: the editor has no list of them.
//

import Foundation

@MainActor extension RoomEditModel {
    /// Nil for a take that has none: then there is no switch.
    func refreshReactions() {
        state.reactions = RoomEditRender.reactionsShown(take: take, choice: doc.reactions)
        state.reactionChoices = state.reactions == nil ? []
            : RoomEditRender.reactionChoices(take: take, choice: doc.reactionsShown)
    }

    func wireReactions(_ actions: inout RoomEditActions) {
        actions.toggleReactions = { [weak self] in
            guard let self, let on = state.reactions else { return }
            change { $0.apply { $0.reactions = !on } }
        }
        actions.toggleReaction = { [weak self] emoji in
            guard let self else { return }
            let now = state.reactionChoices
            guard now.contains(where: { $0.emoji == emoji }) else { return }
            let list = now.filter { $0.emoji == emoji ? !$0.on : $0.on }.map(\.emoji)
            change { $0.apply { $0.reactionsShown = RoomShownReactions(list: list) } }
        }
    }
}
