//
//  ParticipantRecordingRules.swift
//  Greenroom
//
//  Pure: other people recording the meeting on their own computer. Foundation
//  only, test-compiled (Tests/ParticipantRecordingTests.swift).
//  Spec: docs/specs/participant-recording.md.
//
//  Two small ledgers and the words. `RecordRequestQueue` is who has asked and
//  not been answered; `LocalRecorders` is who Zoom says is recording right now.
//  The Zoom delegate (ParticipantRecordingEvents, App/Zoom) feeds them; the island and the
//  People panel read them.
//
import Foundation

/// Someone asking the host to let them record.
struct RecordRequest: Equatable, Identifiable {
    /// Zoom's request id when it gives one, else made here. Names the Zoom handler.
    var id: String
    var userID: UInt32
    var name: String
    var arrivedAt: Date
}

struct RecordRequestQueue: Equatable {
    /// Spec: participant-recording R4.1. Unanswered this long counts as no.
    static let patience: TimeInterval = 60

    /// Oldest first.
    private(set) var pending: [RecordRequest] = []

    /// The one the notice shows.
    var head: RecordRequest? { pending.first }
    /// How many wait behind it.
    var moreCount: Int { max(0, pending.count - 1) }
    var isEmpty: Bool { pending.isEmpty }

    /// Spec: participant-recording R3.4. Asking again while pending replaces the
    /// older request in its place; returns the one that was replaced.
    @discardableResult
    mutating func add(_ request: RecordRequest) -> RecordRequest? {
        if let i = pending.firstIndex(where: { $0.userID == request.userID }) {
            let old = pending[i]
            var fresh = request
            // Keeps the first arrival, so asking again never buys more time.
            fresh.arrivedAt = old.arrivedAt
            pending[i] = fresh
            return old
        }
        pending.append(request)
        return nil
    }

    /// Answered (or being answered) from the notice. Nil when it is not pending.
    @discardableResult
    mutating func answer(_ id: String) -> RecordRequest? {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return nil }
        return pending.remove(at: i)
    }

    /// Spec: participant-recording R4.1, R4.2. Takes out and returns every request
    /// that has waited `patience` since it arrived.
    mutating func expire(now: Date) -> [RecordRequest] {
        let gone = pending.filter { now.timeIntervalSince($0.arrivedAt) >= Self.patience }
        pending.removeAll { r in gone.contains(where: { $0.id == r.id }) }
        return gone
    }

    /// Spec: participant-recording R4.4. They left: nothing to answer.
    @discardableResult
    mutating func drop(users: Set<UInt32>) -> [RecordRequest] {
        let gone = pending.filter { users.contains($0.userID) }
        pending.removeAll { users.contains($0.userID) }
        return gone
    }

    /// Spec: participant-recording R4.5.
    @discardableResult
    mutating func clear() -> [RecordRequest] {
        defer { pending = [] }
        return pending
    }

    /// Seconds before a request counts as no, never below zero.
    func secondsLeft(_ request: RecordRequest, now: Date) -> TimeInterval {
        max(0, Self.patience - now.timeIntervalSince(request.arrivedAt))
    }
}

enum RecordRequestWords {
    /// Spec: participant-recording R2.1.
    static func title(name: String) -> String {
        let who = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(who.isEmpty ? "Someone" : who) asks to record the meeting on their computer."
    }

    /// Spec: participant-recording R3.2.
    static func detail(moreCount: Int) -> String {
        moreCount > 0 ? "and \(moreCount) more" : "They record on their own computer."
    }

    /// Spec: participant-recording R2.3. The status log's lines.
    static func allowed(name: String) -> String { "Allowed \(named(name)) to record" }
    static func denied(name: String) -> String { "Said no to \(named(name))\u{2019}s request to record" }
    static func timedOut(name: String) -> String { "No answer to \(named(name))\u{2019}s request to record, so it counts as no" }

    private static func named(_ name: String) -> String {
        let who = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return who.isEmpty ? "someone" : who
    }
}

/// What Zoom says about a person's own local recording, as plain values.
enum LocalRecordingState: Equatable {
    case none, start, pause, stop, connecting, fail, diskFull

    /// Spec: participant-recording R5.1. A paused recording is still theirs.
    var isRecording: Bool { self == .start || self == .pause }
}

struct LocalRecorders: Equatable {
    private(set) var ids: Set<UInt32> = []

    func isRecording(_ id: UInt32) -> Bool { ids.contains(id) }

    /// Spec: participant-recording R5.1. Returns true when the set changed.
    @discardableResult
    mutating func report(_ state: LocalRecordingState, user: UInt32) -> Bool {
        state.isRecording ? ids.insert(user).inserted : ids.remove(user) != nil
    }

    /// Spec: participant-recording R5.2.
    @discardableResult
    mutating func left(_ users: [UInt32]) -> Bool {
        let before = ids
        ids.subtract(users)
        return ids != before
    }

    /// Spec: participant-recording R5.3.
    mutating func reset() { ids = [] }
}
