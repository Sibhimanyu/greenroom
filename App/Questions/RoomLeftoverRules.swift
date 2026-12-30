//
//  RoomLeftoverRules.swift
//  Greenroom Rooms
//
//  What a Mac that died left on the service (day 27, the host's Mac is gone): an open room's codes and host key, and
//  when the Mac was last alive with it. Pure: whether to use them again, close them, or leave them.
//
import Foundation

enum RoomLeftoverRules {
    struct Leftover: Codable, Equatable {
        /// The saved room (its id): only that one takes the codes again.
        var room: String
        var code: String
        /// A secret: kept in the Keychain (`SecretStore`), never logged.
        var hostKey: String
        var teamCode: String
        var lastAlive: Date
        /// What had been asked for, so it is started again and the people carry on.
        var laptop = false
        var crew = false
    }

    /// As long as the service waits for a host before it ends a room.
    static let window: TimeInterval = 10 * 60
    /// How often an open room says it is alive.
    static let beat: TimeInterval = 10

    /// What the service said to the codes: not asked yet, taken, no, or could not be reached.
    enum Answer: Equatable { case notAsked, accepted, refused, unreachable }

    enum Step: Equatable {
        case reuse
        /// Close it on the service and forget it; a room being opened makes new codes.
        case closeOld
        case nothing
    }

    /// `opening`: the room being opened, or nil at launch with none.
    static func step(_ leftover: Leftover?, opening: String?, now: Date, answer: Answer = .notAsked) -> Step {
        guard let leftover else { return .nothing }
        if answer == .refused { return .closeOld }
        let late = now.timeIntervalSince(leftover.lastAlive) >= window
        guard let opening else { return late ? .closeOld : .nothing }
        // Taken by the service: a long wait for its answer does not turn it away afterwards.
        if answer == .accepted && opening == leftover.room { return .reuse }
        return opening == leftover.room && !late ? .reuse : .closeOld
    }

    /// How long until a leftover nobody opened is closed.
    static func wait(_ leftover: Leftover, now: Date) -> TimeInterval {
        max(0, window - now.timeIntervalSince(leftover.lastAlive))
    }

    static func encode(_ leftover: Leftover) -> String {
        (try? JSONEncoder().encode(leftover)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func decode(_ text: String?) -> Leftover? {
        text.flatMap { try? JSONDecoder().decode(Leftover.self, from: Data($0.utf8)) }
    }
}
