//
//  RoomsListValues.swift
//  Greenroom Rooms
//
//  The pages there are, and what the rooms list draws.
//
import Foundation

// MARK: - Pages

/// Which whole window is showing.
enum RoomsPage: String, Equatable, CaseIterable {
    case rooms, recordings, settings, room, watch, roomSettings, folded
}

// MARK: - The rooms list

/// Things a later run brings. A store lists the ones it can't do yet, and their buttons are not drawn.
enum RoomExtra: String, CaseIterable, Equatable {
    case fold, selfBubble, sections
    case invite, schedule
}

/// Asked before a room or a session is deleted: what is kept and what goes.
struct RoomDeleteQuestion: Equatable {
    var title: String
    var text: String
    var button: String
    var keep = RoomPrompt.cancel
    /// Beside `button`, when people can still watch: stops the share first (`RoomActions.confirmDeleteAndStop`).
    var stopButton: String? = nil
    /// What `button` does.
    var kind = RoomPressKind.destructive

    var prompt: RoomPrompt {
        let stop = stopButton.map { [RoomPress($0, .destructive)] } ?? []
        return RoomPrompt(title: title, text: text,
                          presses: [RoomPress(button, kind)] + stop + [RoomPress(keep, .wayOut)])
    }
}

/// A tag under the large room, such as Questions.
struct RoomsTag: Identifiable, Equatable {
    enum Kind: String { case audienceScreen, questions, camera, remotePeople }
    var kind: Kind
    var title: String
    var id: String { title }
}

struct RoomsCard: Identifiable, Equatable {
    var room: SavedRoom
    /// The line under the name, such as "Last used today".
    var line: String
    var id: UUID { room.id }
}

/// The large room: the next scheduled one, else the last used.
struct RoomsNext: Equatable {
    var room: SavedRoom
    /// "Next, today at 4:00 PM".
    var when: String
    /// "Set up the way you left it on 2 December."
    var setUp: String
    var tags: [RoomsTag]
}

struct RoomsList: Equatable {
    /// One room only: the first-time screen, with `next.room` as that room. Never an empty list.
    var isFirstTime = false
    /// More than five rooms: smaller large room, four across, search, the page scrolls.
    var isMany = false
    var next: RoomsNext
    /// The other rooms, in order.
    var cards: [RoomsCard] = []
    /// Rooms\u{2019} own pictures, where they have one that can be shown.
    var covers: [UUID: URL] = [:]
    var search = ""
    /// Rooms with "Past questions" to show.
    var asked: Set<UUID> = []
    /// A room just made, whose name is selected for typing.
    var renaming: UUID? = nil
    var hides: Set<RoomExtra> = []
    /// An account is there to make a room link with.
    var canMakeLinks = true

    // MARK: Guest links (W-storage)
    /// A short line at the bottom of the list, answered with `toastButton`.
    var message: String? = nil
    /// "Monday talk is saved, 48:20", after a room closed with a recording just made.
    var savedWords: String? = nil
    /// What a room that has gone is still having done for it, once that takes a moment.
    var closing: String? = nil
    var closingStuck = false
    /// Those words are of one that could not be saved: nothing to watch, and this file to find while it is there.
    var savedFailed = false
    /// The room just deleted: named, with the way back beside it.
    var justDeleted: RoomsDeleted?
    var savedShowID: String? = nil
    /// Rooms deleted in the last 30 days, newest first.
    var deleted: [RoomsDeleted] = []
    /// The room whose settings are up over the list, before it is opened.
    var settingsOf: RoomSetupPage? = nil
    var settingsPart = RoomSetupPart.main
}

struct RoomsDeleted: Identifiable, Equatable {
    var id: UUID
    var name: String
    /// "Deleted yesterday".
    var line = ""
    /// The room's picture, by name (`RoomsArt`).
    var photo = ""
    var cover: URL? = nil
}

// MARK: - The room

enum RoomPhase: String, Equatable { case opening, open, live }

/// The recording running now.
struct RoomTake: Equatable {
    var seconds: Int
    var paused = false
}
