//
//  RoomSessionsSendBack.swift
//  Greenroom Rooms
//
//  A recording somebody shared with you, with "can edit": your edited video goes back to their recording, as a video
//  sent from the old editor did. Only a press sends it. Test-compiled.
//

import Foundation

/// Whose recording it is, and why your edit cannot go back to it now (nil when it can).
struct RoomSendBack: Equatable {
    var owner: String
    var why: String?
}

extension RoomSender {

    func sendBack(_ subject: Subject) {
        let file = subject.file
        guard let back = backend().sendBack(folder: subject.folder), back.why == nil, making[file] == nil,
              backend().isEdited(file) else { return }
        wrong = nil
        failed[file] = nil
        written[file] = nil
        sentBack.remove(file)
        let run = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            let draft = FileManager.default.temporaryDirectory.appendingPathComponent("room-back-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: draft) }
            var current: Bool { !Task.isCancelled && self.making[file]?.run == run }
            do {
                let edit = Self.stamp(file)
                try await self.backend().writeEdit(of: file, to: draft) { [weak self] fraction in
                    Task { @MainActor in
                        let percent = Int(fraction * 100)
                        guard let self, self.making[file]?.run == run, percent > self.written[file] ?? 0 else { return }
                        self.written[file] = percent
                        self.progressed(file)
                    }
                }
                guard current else { return }
                self.making[file] = nil
                if Self.stamp(file) != edit {
                    self.failed[file] = "It was changed while it was being got ready, so nothing was sent."
                } else if await self.backend().sendBack(folder: subject.folder, take: file, video: draft,
                                                        length: subject.length) {
                    self.sentBack.insert(file)
                } else {
                    self.failed[file] = "Your edit could not be sent. Try again in a moment."
                }
                self.changed()
            } catch {
                guard current else { return }
                self.making[file] = nil
                self.failed[file] = ["Your edit could not be made ready.", Self.why(error), "Nothing was sent."]
                    .compactMap { $0 }.joined(separator: " ")
                self.changed()
            }
        }
        making[file] = (run, task)
        changed()
    }
}
