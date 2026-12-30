//
//  RoomSessionsEditedLength.swift
//  Greenroom Rooms
//
//  How long an edited recording plays, for the list and Watch: asked once per recording, and again after a change.
//

import Foundation

@MainActor final class RoomEditedLengths {
    /// Nil when the recording is not edited.
    private let measure: (URL) async -> Double?
    private var known: [URL: Double] = [:]
    private var asked: [URL: Int] = [:]
    private var running = 0
    var changed: () -> Void = {}

    init(measure: @escaping (URL) async -> Double?) { self.measure = measure }

    /// The edited length as far as it is known; asking makes it, and `changed` says when it has arrived.
    func seconds(_ file: URL) -> Double? {
        if asked[file] == nil { ask(file) }
        return known[file]
    }

    /// The edited length if it has arrived; does not ask.
    func known(_ file: URL) -> Double? { known[file] }

    /// Edited, as far as it is known.
    func isEdited(_ file: URL) -> Bool { known[file] != nil }

    /// The edit changed. The old length stays until the new one is in.
    func changedEdit(_ file: URL) { ask(file) }

    private func ask(_ file: URL) {
        let turn = (asked[file] ?? 0) + 1
        asked[file] = turn
        Task { [weak self] in
            while let self, self.running >= 3 { await Task.yield(); try? await Task.sleep(nanoseconds: 50_000_000) }
            guard let measure = self?.measure, self?.asked[file] == turn else { return }
            self?.running += 1
            let length = await measure(file)
            self?.running -= 1
            guard let self, self.asked[file] == turn, self.known[file] != length else { return }
            self.known[file] = length
            self.changed()
        }
    }
}
