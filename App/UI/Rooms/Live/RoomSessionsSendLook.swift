//
//  RoomSessionsSendLook.swift
//  Greenroom Rooms
//
//  Send while it is not known whether sharing can be reached: looked at first, then sent or said why not.
//

import Foundation

extension RoomSender {
    func lookThenSend(_ subject: Subject, _ valid: [String]) {
        let file = subject.file
        guard looking.insert(file).inserted else { return }
        Task { [weak self] in
            guard let why = await self?.looked() else { return }
            // Deleted while it was asked: nothing is sent.
            guard let self, self.looking.remove(file) != nil else { return }
            let open = self.subject?.file == file
            if self.backend().connection == .unknown {
                let words = why.isEmpty ? Self.offlineWords : "Nothing was sent. " + why
                if open { self.wrong = words } else { self.warn("\u{201C}\(subject.name)\u{201D}: \(words)") }
            } else if open ? self.card?.stage == .ready : self.backend().connection == .connected {
                self.send(subject, valid)
            } else if !open {
                self.warn("\u{201C}\(subject.name)\u{201D}: nothing was sent. Open Send to see why.")
            }
            self.changed()
        }
    }

    /// Why sharing could not be reached, "" for no answer; never longer than `lookLimit`. A late answer is left to
    /// update the connection by itself.
    private func looked() async -> String {
        let backend = backend(), limit = lookLimit
        return await withCheckedContinuation { done in
            var answered = false
            let end: @MainActor (String) -> Void = { words in
                guard !answered else { return }
                answered = true
                done.resume(returning: words)
            }
            Task { @MainActor in end(await backend.lookAgain() ?? "") }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: limit)
                end("")
            }
        }
    }
}
