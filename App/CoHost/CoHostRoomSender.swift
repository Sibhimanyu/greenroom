//
//  CoHostRoomSender.swift
//  Greenroom Rooms
//
//  Who may press in an open room, checked by the Mac itself whatever the service says, and the one teller of
//  "Allow owner remote control" (`owner-control`). Tests: `Tests/RoomWebOffTests.swift`.
//

import Foundation

extension CoHostRules {
    static let ownerWebOff = "Control from the web is turned off on the Mac."
    static let senderGone = "You are not in this room any more."
    static let senderUnchecked = "Greenroom could not check who you are. Try again."

    enum RoomSenderVerdict: Equatable {
        case allowed(RoomSender)
        case refused(String)
        /// Not in the list this Mac has: it is read again before anything is decided.
        case unlisted
    }

    static func roomSender(id: String, fromOwner: Bool, people: [Person], removing: Set<String>,
                           ownerAllowed: Bool) -> RoomSenderVerdict {
        let listed = people.first { $0.id == id }
        if fromOwner || listed?.isOwner == true {
            guard ownerAllowed else { return .refused(ownerWebOff) }
            return .allowed(.init(role: listed?.role ?? roleOperator, owner: true))
        }
        // Before the list: a removal still on its way to the service leaves them in it.
        if removing.contains(id) { return .refused(senderGone) }
        guard let listed else { return .unlisted }
        return .allowed(.init(role: listed.role))
    }
}

/// Tells the service one value and keeps trying, waiting longer each time, until it is taken or a newer value
/// replaces it.
@MainActor final class OwnerControlTell {
    private var task: Task<Void, Never>?
    private let sleep: (TimeInterval) async -> Void

    init(sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) {
        self.sleep = sleep
    }

    static func delay(after failures: Int) -> TimeInterval { min(30, pow(2, Double(min(max(failures, 1), 8) - 1))) }

    /// `send` answers true once the service has taken it.
    func tell(_ send: @escaping @MainActor () async -> Bool) {
        stop()
        task = Task { [sleep] in
            var failures = 0
            while !Task.isCancelled {
                if await send() { return }
                guard !Task.isCancelled else { return }
                failures += 1
                await sleep(Self.delay(after: failures))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
