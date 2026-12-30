//
//  RoomEditModel+SendPart.swift
//  Greenroom Rooms
//
//  "Send this part" of the editor: the picked stretch made into a file of its own, to send or to keep.
//

import Foundation

extension RoomEditModel {
    // MARK: Send this part

    func openSendPart() {
        guard state.canSendPart, let pick = state.picked else { return }
        player.pause()
        state.sendPart = RoomEditDrawn.sendPart(pick, words: state.pickedWords.map { Array(state.words[$0]) } ?? [],
                                                name: name, in: timeline)
    }

    func write(_ part: RoomEditSendPart, range: ClosedRange<Double>, to url: URL, forLink: Bool) async throws {
        let recipe = try await RoomEditRender.partRecipe(take: take, range: range, words: part.words ? state.words : [],
                                                         tall: part.tall)
        try await RoomEditRender.export(recipe: recipe, take: take, to: url, forLink: forLink) { [weak self] fraction in
            Task { @MainActor in
                if self?.state.sendPart?.busy != nil { self?.state.sendPart?.busy = "Making it, \(Int(fraction * 100))%" }
            }
        }
    }

    /// `temporary`: the file is only handed on. It goes when it is not, a cancel and a failure included.
    func export(to url: URL, temporary: Bool = false, then: @escaping (RoomEditSendPart) -> Void) {
        // One at a time: Return in the name field asks again while one is being made.
        guard var part = state.sendPart, part.busy == nil, let range = state.picked else { return }
        part.busy = "Making it, 0%"
        state.sendPart = part
        exporting = spawn { [weak self] in
            var handedOn = false
            defer {
                if temporary && !handedOn { try? FileManager.default.removeItem(at: url) }
                self?.settleWork()
            }
            do {
                try await self?.write(part, range: range, to: url, forLink: temporary)
                guard let self, !Task.isCancelled, let now = state.sendPart else { return }
                state.sendPart = nil
                handedOn = true
                // The part is made: the pick is let go, so no key removes it from what is being sent.
                actions.pick(nil)
                then(now)
            } catch is CancellationError {
            } catch {
                // Cancelled: whatever stopping it threw is not a failure, and a part started since is left alone.
                guard !Task.isCancelled else { return }
                self?.state.sendPart?.busy = nil
                self?.state.problem = "That part could not be made. Try again. \(error.localizedDescription)"
                if self?.left == true { self?.saidAway("That part was not made", error.localizedDescription) }
                self?.state.sendPart = nil
            }
        }
        holdWork()
    }

    func sendLink() {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("room-part-\(UUID().uuidString).mp4")
        let seconds = state.sendPart?.seconds ?? 0
        export(to: temporary, temporary: true) { [weak self] part in
            self?.sendPart(temporary, 0...seconds, part.name)
        }
    }

    func sendFile() {
        guard let part = state.sendPart, part.busy == nil,
              let url = chooseSave(part.name.replacingOccurrences(of: "/", with: "-") + ".mp4") else { return }
        export(to: url) { [weak self] _ in
            guard let self else { return }
            saidSaved(url.lastPathComponent)
            if left { saidAway("Copy saved", url.lastPathComponent) }
        }
    }
}
