//
//  RoomSignOut.swift
//  Greenroom Rooms
//
//  Signing out, from the avatar menu and from Settings: the same rule and the same question.
//

import Foundation

enum RoomSignOut {
    static func blocked(roomIsOpen: Bool) -> String? { roomIsOpen ? "End the room first, then sign out." : nil }
    static let title = "Sign out of Greenroom?"
    static let text = "Your recordings stay on this Mac. This Mac is also removed from your account."
    static let button = "Sign out"
}
