//
//  RoomGuestLinkValue.swift
//  Greenroom Rooms
//
//  A room's own guest link, as it is saved with the room. Made and kept up by `App/Zoom/RoomGuestLink.swift`.
//  Foundation only: Rooms Sample, the renders and the tests compile it with `RoomValues`.
//
import Foundation

/// What a room keeps about its link. Kept general, so another page can later stand in front of it.
struct RoomGuestLink: Codable, Equatable {
    /// Said wherever the connected account can no longer make links.
    static let accountRanOut = "Your Zoom account needs connecting again before participants can join."

    var provider = "zoom"
    var meetingID: Int64
    var passcode: String
    var joinURL: String
    /// Which account made it (a digest). Empty: the meeting was refused, so the next opening makes another.
    var account: String
    /// The name the meeting was given.
    var name: String
    var made = Date()
    /// The host has been told this meeting has no waiting room.
    var toldOpen: Bool? = nil
    /// The account\u{2019}s personal meeting link: not this room\u{2019}s own, so never renamed, changed or deleted.
    var personal: Bool? = nil

    /// The same meeting, however its address is written.
    static func isSame(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard let one = meetingNumber(a) else { return false }
        return one == meetingNumber(b)
    }

    /// The number a meeting\u{2019}s link ends in; nil for any other address.
    private static func meetingNumber(_ link: String) -> String? {
        guard let parts = URL(string: link)?.pathComponents, parts.count > 2, ["j", "w", "s"].contains(parts[parts.count - 2]),
              let last = parts.last, !last.isEmpty, last.allSatisfy(\.isNumber) else { return nil }
        return last
    }
}
