//
//  RoomWindows.swift
//  Greenroom Rooms
//
//  Sharing one window: the windows to pick from, and what is said when the shared one goes. Foundation only.
//

import Foundation

struct RoomWindowChoice: Identifiable, Equatable {
    /// The window's number while it is open.
    var id: String
    var app: String
    var title: String
    var appID: String
}

struct RoomWindowChooser: Equatable {
    var windows: [RoomWindowChoice]
}

enum RoomWindowWords {
    static let closed = "That window closed. Screen sharing stopped."
    static let outOfSight = "That window is minimised or hidden. Others see its last picture."
    static let another = "Choose another"
    static func all(_ text: String) -> Bool { text == closed || text == outOfSight }
}

/// Is the shared window still being drawn? A window leaves the screen when it is minimised or hidden, and also when
/// you move to another desktop, which the capture follows: only the first is said.
struct RoomWindowWatch: Equatable {
    private var wasOnScreen = false
    private(set) var isOutOfSight = false

    mutating func look(onScreen: Bool, movedDesktop: Bool) {
        if onScreen {
            isOutOfSight = false
        } else if wasOnScreen && !movedDesktop {
            isOutOfSight = true
        }
        wasOnScreen = onScreen
    }
}

/// When the room's live pictures are drawn: while any picture on a page can be seen, or the sharing bar shows one.
/// Each picture answers for itself, by its own token: one that goes away takes only itself with it.
struct RoomPictureDemand {
    private var shown: Set<UUID> = []
    /// Those whose own window cannot be seen. Kept by token, as the word may come after the picture has gone.
    private var unseen: Set<UUID> = []
    var barUp = false

    mutating func show(_ picture: UUID) { shown.insert(picture) }
    mutating func gone(_ picture: UUID) { shown.remove(picture) }
    mutating func saw(_ picture: UUID, _ on: Bool) {
        if on { unseen.remove(picture) } else { unseen.insert(picture) }
    }
    var wanted: Bool { barUp || !shown.isSubset(of: unseen) }
}
