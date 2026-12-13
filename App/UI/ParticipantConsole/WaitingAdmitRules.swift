//
//  WaitingAdmitRules.swift
//  Greenroom
//
//  What a click on Admit or Admit all does on screen, as plain values. Foundation only.
//  Spec: docs/specs/waiting-room-admit.md (R1, R2).
//
//  Zoom takes a person off the waiting list a second or two after the admit call. In
//  between, the button says Admitting and cannot be pressed again. If Zoom says no, or
//  five seconds pass with the person still waiting, the button comes back and one plain
//  line says so.
//
import Foundation

enum AdmitAllButton: Equatable {
    case hidden
    /// "Admit all (N)": N people are waiting.
    case ready(Int)
    /// "Admitting N": N of the people Admit all covered are still waiting for Zoom.
    case admitting(Int)
}

struct WaitingAdmitState: Equatable {
    /// How long Zoom has to take the person off the list.
    static let timeout: TimeInterval = 5
    /// How long the failure line stays.
    static let noticeLife: TimeInterval = 6

    private struct Pending: Equatable {
        var name: String
        var since: Date
        var inBatch: Bool
    }

    private var pending: [UInt32: Pending] = [:]
    /// How many people the last Admit all covered, for "Couldn't admit everyone".
    private var batchSize = 0
    private(set) var notice: String?
    private var noticeAt: Date?

    func isAdmitting(_ id: UInt32) -> Bool { pending[id] != nil }
    var isAdmittingAll: Bool { pending.values.contains { $0.inBatch } }
    var isIdle: Bool { pending.isEmpty && notice == nil }

    func allButton(waiting: Int) -> AdmitAllButton {
        let left = pending.values.filter(\.inBatch).count
        if left > 0 { return .admitting(left) }
        return waiting >= 2 ? .ready(waiting) : .hidden
    }

    /// A click. Returns who to ask Zoom about: nobody already being admitted, so a double
    /// click asks once. A new try clears the old failure line.
    mutating func begin(_ people: [WaitingPerson], all: Bool, now: Date) -> [UInt32] {
        let fresh = people.filter { pending[$0.id] == nil }
        guard !fresh.isEmpty else { return [] }
        notice = nil; noticeAt = nil
        for person in fresh { pending[person.id] = Pending(name: person.name, since: now, inBatch: all) }
        if all { batchSize = fresh.count }
        return fresh.map(\.id)
    }

    /// Zoom confirmed (the person left the waiting list).
    mutating func confirm(_ id: UInt32) { pending.removeValue(forKey: id) }

    /// Zoom returned an error for these.
    mutating func refused(_ ids: [UInt32], now: Date) { fail(ids, now: now) }

    /// A look at who is waiting now. Whoever left is admitted; whoever stayed past the
    /// timeout failed. Also lets an old failure line go.
    mutating func sync(present: Set<UInt32>, now: Date) {
        for id in pending.keys where !present.contains(id) { pending.removeValue(forKey: id) }
        let late = pending.filter { now.timeIntervalSince($0.value.since) >= Self.timeout }.map(\.key)
        if !late.isEmpty { fail(late, now: now) }
        if let at = noticeAt, now.timeIntervalSince(at) >= Self.noticeLife { notice = nil; noticeAt = nil }
    }

    /// When something next needs a look, or nil when nothing does.
    var nextDeadline: Date? {
        let times = pending.values.map { $0.since + Self.timeout } + (noticeAt.map { [$0 + Self.noticeLife] } ?? [])
        return times.min()
    }

    private mutating func fail(_ ids: [UInt32], now: Date) {
        let failed = ids.compactMap { pending.removeValue(forKey: $0) }
        guard !failed.isEmpty else { return }
        let everyone = failed.allSatisfy(\.inBatch) && failed.count == batchSize && batchSize > 1
        notice = WaitingAdmitWords.couldNot(failed.map(\.name), everyone: everyone)
        noticeAt = now
    }
}

enum WaitingAdmitWords {
    static func rowTitle(admitting: Bool) -> String { admitting ? "Admitting\u{2026}" : "Admit" }

    static func allTitle(_ button: AdmitAllButton) -> String {
        switch button {
        case .hidden: return ""
        case .ready(let n): return "Admit all (\(n))"
        case .admitting(let n): return "Admitting \(n)\u{2026}"
        }
    }

    static func couldNot(_ names: [String], everyone: Bool) -> String {
        let clean = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.map { $0.isEmpty ? "that person" : $0 }
        let who: String
        if everyone { who = "everyone" }
        else if clean.count == 1 { who = clean[0] }
        else if clean.count == 2 { who = "\(clean[0]) and \(clean[1])" }
        else { who = "\(clean.count) people" }
        return "Couldn\u{2019}t admit \(who). Try again."
    }
}
