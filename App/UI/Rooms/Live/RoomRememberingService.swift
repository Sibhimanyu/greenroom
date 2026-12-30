//
//  RoomRememberingService.swift
//  Greenroom Rooms
//
//  A room’s meeting requests, each asked once for one join (`RoomCallMemo` in `Store/RoomCallPrep.swift`).
//

import Foundation

/// The meeting calls, remembered: the room's own reads of one join are one request each. A write forgets what it
/// changes before it is made.
@MainActor
struct RoomRememberingService: RoomMeetingService {
    let base: RoomMeetingService
    /// Keeps one account's answers from another's.
    let account: String
    let memo: RoomCallMemo
    /// The sign-in token, before anything is asked side by side: else each would fetch its own.
    var warm: @MainActor () async -> Void = {}
    var early = false

    /// The reads are told apart from the host key and the recording setting, which outlast a join.
    static let reads = "read "

    private func read<T>(_ name: String, _ step: String, _ work: @escaping @MainActor () async throws -> T)
        async throws -> T {
        let warm = warm
        let memo = memo, account = account
        return try await memo.once("\(Self.reads)\(name) \(account)", step, life: RoomCallPrepRules.readLife,
                                   early: early) {
            try await memo.once("token \(account)", "sign-in token", life: 0, early: true) { await warm() }
            return try await work()
        }
    }

    private func detailsKey(_ id: Int64) -> String { "\(Self.reads)details \(id) \(account)" }

    func meetingDetails(id: Int64) async throws -> [String: Any] {
        let base = base
        return try await read("details \(id)", "meeting settings read") { try await base.meetingDetails(id: id) }
    }

    func liveMeetings() async -> [Int64] {
        let base = base
        return (try? await read("live", "running meetings checked") { await base.liveMeetings() }) ?? []
    }

    func personalRoom() async -> ZoomPersonalRoom.Lookup {
        let base = base
        return (try? await read("personal", "personal link read") { await base.personalRoom() }) ?? .failed("")
    }

    func createScheduledMeeting(_ spec: NewMeetingRequest) async throws
        -> ZoomServerToServerClient.CreatedScheduledMeeting {
        try await base.createScheduledMeeting(spec)
    }

    func patchMeeting(id: Int64, body: [String: Any]) async throws {
        let key = detailsKey(id)
        memo.forget { $0 == key }
        try await base.patchMeeting(id: id, body: body)
    }

    func deleteScheduledMeeting(id: Int64) async throws {
        let key = detailsKey(id)
        memo.forget { $0 == key }
        try await base.deleteScheduledMeeting(id: id)
    }

    /// The host key, fetched once and kept for a while.
    func hostKey(_ fetch: @escaping @MainActor () async throws -> String) async throws -> String {
        let warm = warm
        let memo = memo, account = account
        return try await memo.once("key \(account)", "host key", life: RoomCallPrepRules.keyLife, early: early) {
            try await memo.once("token \(account)", "sign-in token", life: 0, early: true) { await warm() }
            return try await fetch()
        }
    }

    /// Everything a join of `link` will read, side by side. `link` is nil with none of this account's yet: a meeting
    /// is never made early.
    func readAhead(_ link: RoomGuestLink?, hostKey fetch: @escaping @MainActor () async throws -> String) async {
        var ahead = self
        ahead.early = true
        async let key: Void = { _ = try? await ahead.hostKey(fetch) }()
        async let live: Void = { _ = await ahead.liveMeetings() }()
        async let details: Void = {
            guard let link else { return }
            if link.personal == true { _ = await ahead.personalRoom() }
            _ = try? await ahead.meetingDetails(id: link.meetingID)
        }()
        _ = await (key, live, details)
    }
}
