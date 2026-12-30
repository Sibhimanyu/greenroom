//
//  RoomHelperMail.swift
//  Greenroom Rooms
//
//  The line to the people helping (`RoomHelperChat` reads and writes over it), and what the service refused, said
//  until OK. Foundation only, so the tests drive it with a stand-in line.
//

import Combine
import Foundation

/// The room's helpers' records on the service (`CoordinatorController+RoomEngine.swift`).
@MainActor protocol RoomHelperLine: AnyObject {
    /// What was written after `after`; nil when it can't be read now.
    func roomHelperRecords(after: Int) async -> (records: [CrewRules.Record], last: Int)?
    /// The stored message, or why it did not go. The same `cid` never makes two.
    func roomHelperSend(cid: String, to: String, text: String, inZoom: Bool) async -> (message: CrewRules.Message?, why: String?)
    var roomHelperRefusals: AnyPublisher<String, Never> { get }
}

@MainActor final class RoomHelperMail {
    /// The open visit's notes; nil with no room.
    var read: () -> RoomHelperNotes? = { nil }
    var write: (RoomHelperNotes) -> Void = { _ in }
    var changed: () -> Void = {}
    private var refusals: AnyCancellable?

    init(line: RoomHelperLine) {
        refusals = line.roomHelperRefusals.sink { [weak self] words in MainActor.assumeIsolated { self?.refused(words) } }
    }

    /// The answer to a press.
    private func refused(_ words: String) {
        guard var notes = read() else { return }
        notes.arrive([RoomHelperNote(id: "refused:\(UUID().uuidString)", text: words)])
        write(notes)
        changed()
    }
}
