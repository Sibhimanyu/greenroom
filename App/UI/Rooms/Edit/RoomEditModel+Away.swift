//
//  RoomEditModel+Away.swift
//  Greenroom Rooms
//
//  Adding a recording and making a part take a while, and the editor\u{2019}s page can go meanwhile: Back, the room or
//  its window closing, Settings, Stop from the menu bar. The work carries on and its editor is kept until it ends;
//  Edit on the same recording shows it again. Only Quit and Delete stop it, and each says so in its own question.
//

import Foundation

extension RoomEditModel {
    /// Every editor at work, on screen or not.
    private static var atWork: [ObjectIdentifier: RoomEditModel] = [:]

    var hasWork: Bool { !adding.isEmpty || state.sendPart?.busy != nil }

    func holdWork() {
        if hasWork { Self.atWork[ObjectIdentifier(self)] = self }
    }

    /// Something ended. With the page gone and nothing left, the editor is closed as leaving would have.
    func settleWork() {
        guard !hasWork else { return }
        release()
        if left { close() }
    }

    /// Closed, or done: no longer held, and nothing of it is at work.
    func release() { Self.atWork[ObjectIdentifier(self)] = nil }

    /// The page went. With nothing at work that is the end of this editor.
    func pageLeft() {
        guard hasWork else { return close() }
        left = true
        player.pause()
        state.playing = false
        state.asksStopAdding = false
        announce()
    }

    /// The editor kept for this recording, to be shown again.
    static func kept(for take: URL) -> RoomEditModel? {
        guard let found = atWork.values.first(where: { $0.left && !$0.closed && $0.take.path == take.path }) else { return nil }
        found.left = false
        return found
    }

    /// What Quit would lose; nil for nothing.
    static var quitLoses: String? {
        RoomAskFirst.workLost(adding: atWork.values.contains { !$0.adding.isEmpty },
                              making: RoomSendPart.beingCut > 0
                                  || atWork.values.contains { $0.state.sendPart?.busy != nil })
    }

    private func edits(_ file: URL) -> Bool { take.path == file.path }

    /// Something is still being made with this recording: from it, or into it.
    static func isAtWork(with file: URL) -> Bool {
        atWork.values.contains { $0.edits(file) || $0.addingFrom.values.contains { $0.path == file.path } }
    }

    /// The recording is being deleted.
    static func stopWork(with file: URL) {
        for model in Array(atWork.values) {
            if model.edits(file) {
                model.forgetEdit()
                model.close()
                model.adding = [:]
                model.addingFrom = [:]
                model.state.sendPart = nil
            } else {
                for (id, url) in model.addingFrom where url.path == file.path { model.adding[id]?.cancel() }
            }
        }
    }
}
