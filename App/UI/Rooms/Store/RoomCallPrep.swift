//
//  RoomCallPrep.swift
//  Greenroom Rooms
//
//  Getting a room's call ready sooner (night 3, Q2): the reads it needs are asked side by side, as early as the room
//  starts opening, and what was just heard is not asked again. Reads only: nothing here makes, changes or ends a
//  meeting, and nothing is kept beyond memory. Foundation only; compiled by the tests.
//

import Foundation

enum RoomCallPrepRules {
    /// How long a read stands for the join that follows it. Longer than a slow room takes to come up, short enough
    /// that "another meeting is running" is still true.
    static let readLife: TimeInterval = 8
    /// The host key. Zoom's lasts two hours.
    static let keyLife: TimeInterval = 600
    /// "Record to computer files" as last answered.
    static let recordingLife: TimeInterval = 600

    /// Whether a room that is still opening is got ready for its call: only one whose participants are on, that will
    /// start a call by itself, with something to ask and somewhere to ask it.
    static func prepares(isOpen: Bool, isUp: Bool, closing: Bool, participants: Bool, oneLink: Bool,
                         accountReady: Bool, online: Bool) -> Bool {
        isOpen && !isUp && !closing && participants && !oneLink && accountReady && online
    }
}

/// One line per step of getting into a call, with its milliseconds. Step names only, never what was read.
enum RoomCallTiming {
    static func took(_ step: String, _ seconds: TimeInterval) -> String {
        "Room call: \(step), \(Int((seconds * 1000).rounded())) ms."
    }

    static func known(_ step: String) -> String { "Room call: \(step) already known, not asked again." }
}

/// What was asked a moment ago, or is being asked now. One request for one question.
@MainActor
final class RoomCallMemo {
    private struct Box: @unchecked Sendable { let value: Any }
    private struct Entry {
        let id: Int
        let task: Task<Box, Error>
        /// Nil while it is being asked.
        var expires: TimeInterval?
    }

    private var entries: [String: Entry] = [:]
    private var asked = 0
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var log: (String) -> Void = { _ in }

    /// `early`: asked before anyone needs it. A failure met early is told once to whoever does need it, without
    /// asking again; after that, and at once for a failure of the network, it is asked afresh.
    func once<T>(_ key: String, _ step: String, life: TimeInterval, early: Bool = false,
                 _ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let entry: Entry
        if let kept = entries[key], kept.expires.map({ $0 > clock() }) ?? true {
            entry = kept
            if !early && kept.expires != nil { log(RoomCallTiming.known(step)) }
        } else {
            asked += 1
            let id = asked
            let began = clock()
            let task = Task { @MainActor [weak self] () throws -> Box in
                do {
                    let value = try await work()
                    self?.answered(key, id, step, began, life: life, failure: nil)
                    return Box(value: value)
                } catch {
                    self?.answered(key, id, step, began, life: life, failure: error)
                    throw error
                }
            }
            entry = Entry(id: id, task: task, expires: nil)
            entries[key] = entry
        }
        do {
            let box = try await entry.task.value
            guard let value = box.value as? T else { throw CancellationError() }
            return value
        } catch {
            if !early && entries[key]?.id == entry.id { entries[key] = nil }
            throw error
        }
    }

    private func answered(_ key: String, _ id: Int, _ step: String, _ began: TimeInterval, life: TimeInterval,
                          failure: Error?) {
        // Forgotten meanwhile: nothing of it is kept, or said.
        guard entries[key]?.id == id else { return }
        log(RoomCallTiming.took(failure == nil ? step : "\(step) failed", clock() - began))
        if failure is URLError { entries[key] = nil } else { entries[key]?.expires = clock() + life }
    }

    /// What has not answered by the time a join is over is not waited for again.
    func forgetUnanswered() {
        entries = entries.filter { $0.value.expires != nil }
    }

    func forget(_ matching: (String) -> Bool, cancel: Bool = false) {
        for key in entries.keys.filter(matching) {
            if cancel { entries[key]?.task.cancel() }
            entries[key] = nil
        }
    }
}
