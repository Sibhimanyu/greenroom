//
//  RoomSharingStand.swift
//  Greenroom Rooms
//
//  Where the room stands: its window, the small bar, or both (step 13). Pure.
//

import Foundation

/// What only the room's window can show.
enum RoomNeed: Hashable { case sheet, page(RoomsPage), phone, question }

/// The room window, the bar, or the room opened again with the share still going. The bar stands for a shared
/// screen, and for a room left running when its window was closed, shared or not.
struct RoomSharing: Equatable {
    enum Stand: Equatable { case room, bar, beside }

    static let lostWords = "Screen sharing stopped."

    private(set) var stand = Stand.room
    private var stoppedByYou = false

    /// You are sharing your screen, the room folded or not: what frosts our windows.
    private(set) var sharesScreen = false
    /// "Leave it running": the bar stays until the room is opened again or closed.
    private(set) var leftRunning = false
    /// What needed the room when it was left: folding does not undo itself for that.
    private var held: Set<RoomNeed>?

    /// True when the share ended by itself, which is said once.
    mutating func follow(sharing: Bool, roomOpen: Bool) -> Bool {
        if !roomOpen { leftRunning = false }
        if sharing && roomOpen {
            if !sharesScreen {
                sharesScreen = true
                stoppedByYou = false
                if stand == .room { stand = .bar }
            }
            return false
        }
        let lost = sharesScreen && roomOpen && !stoppedByYou
        sharesScreen = false
        stand = leftRunning ? .bar : .room
        stoppedByYou = false
        return lost
    }

    /// What can only be drawn on the room window: a sheet, another page, the phone's code.
    static func needsRoom(sheet: Bool, page: RoomsPage, phonePairing: Bool, question: Bool = false) -> Bool {
        !needs(sheet: sheet, page: page, phonePairing: phonePairing, question: question).isEmpty
    }

    static func needs(sheet: Bool, page: RoomsPage, phonePairing: Bool, question: Bool = false) -> Set<RoomNeed> {
        var needs: Set<RoomNeed> = []
        if sheet { needs.insert(.sheet) }
        if page != .room { needs.insert(.page(page)) }
        if phonePairing { needs.insert(.phone) }
        if question { needs.insert(.question) }
        return needs
    }

    /// Whether the room has to open for `needs`. In a room left running, only for what was not there when it was left.
    mutating func wantsRoom(_ needs: Set<RoomNeed>) -> Bool {
        guard leftRunning else { return !needs.isEmpty }
        let before = held ?? needs
        held = before.intersection(needs)
        return !needs.subtracting(before).isEmpty
    }

    /// Open the room, or anything only the room can show.
    mutating func openRoom() {
        if stand == .bar { stand = sharesScreen ? .beside : .room }
        leftRunning = false
    }
    mutating func leaveRunning() {
        stand = .bar
        leftRunning = true
        held = nil
    }
    mutating func fold() { if stand == .beside { stand = .bar } }
    mutating func youStopped() { stoppedByYou = true }
    /// The whiteboard is drawn in the room itself: the room is up, and nothing ended.
    mutating func toBoard() {
        stand = leftRunning ? .bar : .room
        sharesScreen = false
        stoppedByYou = false
        wasDrawing = false
    }

    private var wasDrawing = false
    /// The drawing tools are on the bar. Starting to draw folds an open room, unless only the room can show
    /// something. True when the room is wanted back while drawing: end it, or the canvas lies over the room.
    mutating func followDrawing(_ up: Bool, needsRoom: Bool) -> Bool {
        defer { wasDrawing = up }
        guard up else { return false }
        if !wasDrawing && !needsRoom { fold(); return false }
        return stand == .beside
    }
}
