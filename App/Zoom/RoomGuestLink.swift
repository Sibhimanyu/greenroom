//
//  RoomGuestLink.swift
//  Greenroom Rooms
//
//  Each room keeps one guest link (plans/rooms/briefs/step11-room-link.md): a meeting with no fixed time, waiting
//  room on, made once and started as host every time after. This file finds or makes it; it starts nothing and ends
//  no meeting. The link carries the passcode: never log it. Foundation only; compiled by the tests.
//
import Foundation

/// The calls a room's meeting needs. `ZoomRESTAccess` in the app, a stub in the tests.
@MainActor
protocol RoomMeetingService {
    func createScheduledMeeting(_ spec: NewMeetingRequest) async throws -> ZoomServerToServerClient.CreatedScheduledMeeting
    func meetingDetails(id: Int64) async throws -> [String: Any]
    func patchMeeting(id: Int64, body: [String: Any]) async throws
    func deleteScheduledMeeting(id: Int64) async throws
    func liveMeetings() async -> [Int64]
    /// Read only: the account's personal meeting.
    func personalRoom() async -> ZoomPersonalRoom.Lookup
}

extension RoomMeetingService {
    func personalRoom() async -> ZoomPersonalRoom.Lookup { .failed("") }
}

enum RoomMeetingError: LocalizedError, Equatable {
    case anotherMeetingRunning
    /// The personal meeting is live somewhere else: it is left alone, and never joined over.
    case personalInUse
    /// Whether it is running could not be read: not taken for free.
    case personalUnknown

    static let anotherMeetingWords = "Another meeting is running on this account. End it, then try again."
    static let personalInUseWords = "Your personal meeting link is already in use on another device. That meeting was left running."
    static let personalUnknownWords = "Your personal meeting link couldn\u{2019}t be checked just now, so nothing was started on it."
    var errorDescription: String? {
        switch self {
        case .anotherMeetingRunning: return Self.anotherMeetingWords
        case .personalInUse: return Self.personalInUseWords
        case .personalUnknown: return Self.personalUnknownWords
        }
    }
}

/// What this opening of the room knows of the personal meeting it hosts. In memory only: rooms are not reopened
/// after a crash, so nothing of it is kept there either.
struct RoomPersonalOpening: Equatable {
    enum Verdict: Equatable { case join, inUse, unknown }

    /// Seen not running, and being joined.
    private var free: Int64?
    /// Got into after being seen free: this Mac started it.
    private var started: Int64?

    /// `running` nil: it could not be read, which is not "free". The one this opening started is its own to rejoin.
    mutating func verdict(_ number: Int64, running: Bool?) -> Verdict {
        if running == false {
            free = number
            return .join
        }
        if started == number { return .join }
        free = nil
        return running == true ? .inUse : .unknown
    }

    mutating func joined(_ number: Int64) { if free == number { started = number } }
    func mayEnd(_ number: Int64) -> Bool { started == number }
    /// Ended on purpose, or another opening.
    mutating func ended() { self = RoomPersonalOpening() }
}

/// One find-or-make at a time for each room. Two at once would each see no link and make one each, and the later
/// save would win over the one already copied; the second waits and finds what the first saved.
@MainActor
final class RoomLinkTurns {
    private var last: [String: Task<Void, Never>] = [:]

    func take<T: Sendable>(_ key: String, _ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let before = last[key]
        let task = Task { @MainActor in
            await before?.value
            return try await work()
        }
        last[key] = Task { _ = try? await task.value }
        return try await task.value
    }
}

@MainActor
struct RoomMeetings {
    let service: RoomMeetingService
    let account: String
    /// Personal meeting numbers: nothing here ever renames, changes or deletes one.
    var protected: Set<Int64> = []

    /// Not a meeting of this room's making.
    private func isNotOurs(_ link: RoomGuestLink) -> Bool { link.personal == true || protected.contains(link.meetingID) }

    static let newLinkWords = "This room has a new link. Send it again."
    static let openWords = "Anyone with the link can come straight in. Your account doesn\u{2019}t allow a waiting room."
    static let oldLinkStaysWords = "The old link still works: its meeting couldn\u{2019}t be deleted."
    static let personalOpenWords = "Your personal meeting link lets people in without asking."
    static let personalGoneWords = "Your account no longer has that personal meeting link. This room uses its own link again."
    static let personalFailedWords = "Your personal meeting link couldn\u{2019}t be started, so this room uses its own link for now."

    /// The room's meeting. The one place that chooses its kind: no fixed time.
    static func spec(_ name: String) -> NewMeetingRequest {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var spec = NewMeetingRequest(name: typed.isEmpty ? "Room" : typed)
        spec.kind = .noFixedTime
        spec.options.studentsJoinDirectly = false   // the waiting room, always
        spec.options.joinBeforeHost = false
        return spec
    }

    /// Only Zoom saying so: never a network failure, a missing permission or an expired sign-in.
    static func isGone(_ error: Error) -> Bool {
        if error is URLError { return false }
        let text = error.localizedDescription.lowercased()
        return ["meeting does not exist", "meeting is not found", "meeting not found", "meeting has expired"]
            .contains { text.contains($0) }
    }

    /// Reads back whether the waiting room is really on. True only when it is known to be off and cannot be turned
    /// on: the account forced it. The meeting then at least has a passcode (the link carries it), and nobody joins
    /// before the host. Signing in is not demanded: that would keep out guests who were sent the link.
    /// Never throws: nothing here may stop a room.
    func isLeftOpen(_ link: inout RoomGuestLink) async -> Bool {
        guard !isNotOurs(link) else { return false }
        func waitingRoom(_ details: [String: Any]) -> Bool? { (details["settings"] as? [String: Any])?["waiting_room"] as? Bool }
        guard var details = try? await service.meetingDetails(id: link.meetingID), waitingRoom(details) == false else { return false }
        try? await service.patchMeeting(id: link.meetingID,
                                        body: ["settings": ["waiting_room": true, "join_before_host": false]])
        if let again = try? await service.meetingDetails(id: link.meetingID) { details = again }
        guard waitingRoom(details) == false else { return false }
        if (details["password"] as? String)?.isEmpty == true {
            let passcode = String(Int.random(in: 100_000...999_999))
            if (try? await service.patchMeeting(id: link.meetingID, body: ["password": passcode])) != nil,
               let now = try? await service.meetingDetails(id: link.meetingID), let url = now["join_url"] as? String {
                link.passcode = passcode
                link.joinURL = url
            }
        }
        return true
    }

    /// The link to host for this room: the stored one, else a new one. `replaced` when people hold an old one.
    /// Throws when a new one cannot be made, or when the network fails (the stored one is then kept).
    func link(name: String, stored: RoomGuestLink?) async throws -> (link: RoomGuestLink, replaced: Bool) {
        guard var link = stored else { return (try await make(name), false) }
        // Never looked at as ours: not made again, not patched.
        guard !isNotOurs(link) else { return (link, false) }
        guard link.account == account else { return (try await make(name), true) }
        let details: [String: Any]
        do {
            details = try await service.meetingDetails(id: link.meetingID)
        } catch {
            if Self.isGone(error) { return (try await make(name), true) }
            if error is URLError { throw error }
            return (link, false)   // it cannot be read (a missing permission): start it as it is
        }
        var patch: [String: Any] = [:]
        let settings = details["settings"] as? [String: Any]
        if settings?["waiting_room"] as? Bool == false || settings?["join_before_host"] as? Bool == true {
            patch["settings"] = ["waiting_room": true, "join_before_host": false]
        }
        let wanted = Self.spec(name).trimmedName
        if wanted != link.name { patch["topic"] = wanted }
        if !patch.isEmpty, (try? await service.patchMeeting(id: link.meetingID, body: patch)) != nil { link.name = wanted }
        // A passcode changed elsewhere changes the link with it.
        if let url = details["join_url"] as? String, !url.isEmpty { link.joinURL = url }
        if let passcode = details["password"] as? String { link.passcode = passcode }
        return (link, false)
    }

    func make(_ name: String) async throws -> RoomGuestLink {
        let spec = Self.spec(name)
        let made = try await service.createScheduledMeeting(spec)
        return RoomGuestLink(meetingID: made.id, passcode: made.password, joinURL: made.joinURL,
                             account: account, name: spec.trimmedName)
    }

    /// Whether some other meeting is live on the account. It is left alone.
    func anotherIsRunning(than id: Int64) async -> Bool {
        await service.liveMeetings().contains { $0 != id }
    }

    /// Renames the room's meeting. False when it was not (another account's, or Zoom refused).
    @discardableResult
    func rename(_ link: RoomGuestLink, to name: String) async -> Bool {
        guard link.account == account, !isNotOurs(link) else { return false }
        return (try? await service.patchMeeting(id: link.meetingID, body: ["topic": Self.spec(name).trimmedName])) != nil
    }

    /// Deletes the room's meeting, so its link stops working. False when it is still there.
    @discardableResult
    func delete(_ link: RoomGuestLink) async -> Bool {
        // Nothing of ours to take away, so nothing is said to be left over.
        guard !isNotOurs(link) else { return true }
        guard link.account == account else { return false }
        do { try await service.deleteScheduledMeeting(id: link.meetingID) } catch { return Self.isGone(error) }
        return true
    }

    // MARK: The personal meeting link (day 26). Read only: nothing below writes to the account.

    /// The account's personal meeting as a room keeps it. The passcode is the one its link carries.
    func personalLink(_ room: ZoomPersonalRoom) -> RoomGuestLink {
        RoomGuestLink(meetingID: room.number,
                      passcode: ZoomMeetingLinkParser.parse(room.joinURL)?.password ?? "",
                      joinURL: room.joinURL, account: account, name: "", personal: true)
    }

    /// The same, with its waiting room read, so that an open door is known before the link is copied or sent.
    func personalFound(_ room: ZoomPersonalRoom) async -> RoomGuestLink {
        var link = personalLink(room)
        let details = try? await service.meetingDetails(id: link.meetingID)
        link.toldOpen = Self.letsStraightIn(details)
        return link
    }

    /// What a room keeps once its link has been read again. An open door is left for the call's start to say; one
    /// that was closed again is forgotten.
    static func kept(_ stored: RoomGuestLink, now found: RoomGuestLink) -> RoomGuestLink {
        var now = found
        now.made = stored.made
        now.toldOpen = found.toldOpen == false ? false : stored.toldOpen
        return now
    }

    private static func letsStraightIn(_ details: [String: Any]?) -> Bool? {
        ((details?["settings"] as? [String: Any])?["waiting_room"] as? Bool).map { !$0 }
    }

    /// `stored` as the account has it now. Nil only when the account has another number, or is another account; an
    /// answer that does not come, or one with no number in it, leaves it as it was.
    func personalNow(_ stored: RoomGuestLink) async -> RoomGuestLink? {
        guard stored.account == account else { return nil }
        switch await service.personalRoom() {
        case .room(let room, _):
            guard room.number == stored.meetingID else { return nil }
            var now = personalLink(room)
            now.made = stored.made
            now.toldOpen = stored.toldOpen
            return now
        case .noRoom, .missingScope, .failed: return stored
        }
    }

    /// Whether the personal meeting is running (nil: it could not be read), and whether it lets people in without
    /// asking (nil the same). Throws only without a network.
    func personalState(_ link: RoomGuestLink) async throws -> (running: Bool?, letsStraightIn: Bool?) {
        var details: [String: Any] = [:]
        do {
            details = try await service.meetingDetails(id: link.meetingID)
        } catch {
            if error is URLError { throw error }
        }
        // Asked both ways: either may be refused for want of a permission.
        let status = details["status"] as? String
        var running: Bool? = status == "started" ? true : (status == "waiting" || status == "finished" ? false : nil)
        // The list is empty when it cannot be read, so it can only say that it is running.
        if running != true, await service.liveMeetings().contains(link.meetingID) { running = true }
        return (running, Self.letsStraightIn(details))
    }
}
