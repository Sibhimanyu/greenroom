//
//  LiveRoomStore+Past.swift
//  Greenroom Rooms
//
//  "Past questions" wired to the questions service: what it has is kept, at quit too.
//

import AppKit
import Combine

extension LiveRoomStore {
    var pastQuestions: RoomPastPage? { past.page }

    func makePast() -> RoomPastPresses {
        let made = RoomPastPresses(keeper: RoomPastKeeper(appData: AppIdentity.supportFolder))
        let service = QuestionsService.shared
        made.openRoom = { [weak self] in self?.openID }
        made.roomName = { [weak self] in self?.library.room($0)?.name ?? "" }
        made.waitingNow = {
            Set(service.questions.filter { $0.status == .new || $0.status == .shown }.map(\.id))
        }
        made.canAsk = { [weak self] in self?.current?.questionsLink != nil && self?.current?.questionsSignIn == nil }
        made.add = { await service.addQuestion($0, name: $1, quiet: true) }
        made.ask = { [weak self] in self?.panels.ask($0, then: $1) }
        made.copy = { [weak self] in self?.put($0) }
        made.say = { [weak self] in self?.saying.say($0) }
        made.bringForward = { [weak self] in self?.bringRoomForward() }
        made.redraw = { [weak self] in self?.objectWillChange.send(); self?.sync(); self?.publishList() }
        return made
    }

    func followPast() {
        let service = QuestionsService.shared
        // The value handed over is the new one; the code is already current when a list arrives.
        service.$code.sink { [weak self] code in
            MainActor.assumeIsolated {
                guard let self, let code, let id = self.openID else { return }
                self.past.keeper.bind(code: code, room: id)
            }
        }.store(in: &bag)
        service.$questions.sink { [weak self] list in
            MainActor.assumeIsolated {
                guard let self, !list.isEmpty else { return }
                self.past.keeper.take(list.map(\.kept), code: service.code, room: self.openID)
            }
        }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.past.keeper.flush(wait: true) } }
            .store(in: &bag)
    }
}
