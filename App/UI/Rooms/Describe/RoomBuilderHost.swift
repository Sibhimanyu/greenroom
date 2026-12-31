//
//  RoomBuilderHost.swift
//  Greenroom Rooms
//
//  The builder over the rooms window: opened from the new-room card and from a room\u{2019}s settings through the
//  environment, so neither has to know where the page lives.
//

import SwiftUI

private struct RoomBuilderDoorKey: EnvironmentKey {
    static let defaultValue: ((RoomBuilderTarget) -> Void)? = nil
}

extension EnvironmentValues {
    /// Nil where there is nowhere to show it: then nothing offers it.
    var openRoomBuilder: ((RoomBuilderTarget) -> Void)? {
        get { self[RoomBuilderDoorKey.self] }
        set { self[RoomBuilderDoorKey.self] = newValue }
    }
}

struct RoomBuilderHost: ViewModifier {
    /// The rooms whose settings can be on screen now: the one over the list, and the open one.
    let settings: [RoomSetupPage]
    /// The open room.
    let open: UUID?
    let actions: RoomActions
    @ObservedObject var door: RoomLayoutDoor
    /// The room is asking something on a sheet of its own.
    let covered: Bool

    @State private var target: RoomBuilderTarget?

    private var existing: RoomSetupPage? {
        if case .room(let id) = target { return settings.first { $0.room.id == id } }
        return nil
    }
    private var up: Bool { target == .new || existing != nil }
    /// Stepped aside for a question or the layout editor: hidden, never removed, so it comes back as it was.
    private var aside: Bool { covered || door.editor != nil }
    private var shown: Bool { up && !aside }

    func body(content: Content) -> some View {
        content
            .environment(\.openRoomBuilder) { to in
                RoomsMenus.shared.close()
                if target != to { drop() }
                target = to
            }
            .transformEnvironment(\.roomsPictureCovered) { $0 = $0 || shown }
            .roomsBehind(shown)
            .overlay {
                if up, let target, let facts = facts() {
                    RoomLivePage(model: .onThisMac(existing: existing, facts: facts), existing: existing, actions: actions,
                                 anotherRoomOpen: existing == nil && open != nil, aside: aside, close: drop)
                        .id(target == .new ? nil : existing?.room.id)
                        .opacity(aside ? 0 : 1)
                        .allowsHitTesting(!aside)
                        .roomsBehind(aside)
                }
            }
            // The room it was for is no longer there to look at.
            // With a room half set up, the window asks before it goes, open room or not.
            .onChange(of: up) { _, up in if up { actions.guardWindow() } else { drop() } }
    }

    /// The page is left for good: nothing of it is kept, or waiting to be saved.
    private func drop() {
        target = nil
        door.leaveBuilder()
        actions.unsaved(.builder, false)
        actions.unsaved(.draft, false)
    }

    /// What a change to this room needs to know.
    private func facts() -> RoomChangeFacts? {
        let now = actions.setup.builderFacts()
        guard let page = existing else { return now }
        var facts = RoomChangeFacts(page: page)
        facts.displays = now.displays
        facts.appCountdown = now.appCountdown
        facts.appBackground = now.appBackground
        facts.ownPicture = now.ownPicture
        facts.personalLink = now.personalLink
        facts.firstCamera = page.room.cameraUID ?? now.firstCamera
        facts.extraMics = now.extraMics
        facts.linkWaits = page.room.id == open && now.linkWaits
        facts.questionsReason = now.questionsReason
        facts.guestsCanWork = now.guestsCanWork
        facts.isOpen = page.room.id == open
        facts.questionsLost = facts.isOpen ? actions.setup.questionsLost() : 0
        return facts
    }
}
