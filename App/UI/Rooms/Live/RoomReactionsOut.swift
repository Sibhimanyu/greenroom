//
//  RoomReactionsOut.swift
//  Greenroom Rooms
//
//  Day 28: what leaves the room of its reactions. Each one that comes in (`RoomReacting.arrivals`) rises on the
//  audience screen and in the recording, each while its own "Reactions" switch is on. They are never in the MP4:
//  the program draws them into the previews of the recording (with or without a take), and a take draws them from its own log
//  (`RoomTakeReactions`, written by `RoomReactionKeeper`). No names go anywhere.
//

import Combine
import Foundation

@MainActor final class RoomReactionsOut {
    private let coordinator: CoordinatorController
    /// The audience screen's, which is to be drawn with them.
    var audience: (RoomFloats) -> Void = { _ in }
    private var screen = RoomFloats(), take = RoomFloats()
    private var screenOn = false, takeOn = false
    /// Which of them the screens draw. A change counts for the ones that come after it.
    private var shown = RoomShownReactions.standard
    /// The last take `take` was filled in: a new one starts with none.
    private var takeBegan: Double?
    private var waiting: [RoomReactionArrival] = []
    private var listening: AnyCancellable?

    /// The most of one kind looked at from one message: the rest could only be dropped.
    private static let most = 32

    init(coordinator: CoordinatorController) { self.coordinator = coordinator }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func follow(_ reacting: RoomReacting, screen: Bool, recording: Bool, shown: RoomShownReactions) {
        takeOn = recording
        self.shown = shown
        coordinator.program?.setRoomFloats(take, recording: recording, shown: shown)
        // Off takes them off the screen at once. In a recording the ones already up finish their way.
        if screenOn, !screen { self.screen = RoomFloats(); audience(self.screen) }
        screenOn = screen
        guard listening == nil else { return }
        listening = reacting.arrivals.sink { [weak self] arrival in
            guard let self else { return }
            self.waiting.append(arrival)
            // The kinds of one message arrive one after another: taken together once they are all in.
            if self.waiting.count == 1 {
                DispatchQueue.main.async { MainActor.assumeIsolated { self.takeIn() } }
            }
        }
    }

    /// The room has closed.
    func end() {
        screen = RoomFloats()
        take = RoomFloats()
        screenOn = false
        takeOn = false
        waiting = []
        coordinator.program?.setRoomFloats(take, recording: false)
        audience(screen)
    }

    /// One of each kind in turn, so a flood of one does not keep the others out.
    private func takeIn() {
        var left = waiting.filter { shown.shows($0.emoji) }.map { (emoji: $0.emoji, at: $0.at, count: min($0.count, Self.most)) }
        waiting = []
        guard screenOn || takeOn else { return }
        screen.prune(at: now)
        take.prune(at: now)
        while left.contains(where: { $0.count > 0 }) {
            for i in left.indices where left[i].count > 0 {
                left[i].count -= 1
                one(left[i].emoji, at: left[i].at)
            }
        }
        coordinator.program?.setRoomFloats(take, recording: takeOn, shown: shown)
        if screenOn { audience(screen) }
    }

    private func one(_ emoji: String, at: TimeInterval) {
        let id = UUID().uuidString
        if screenOn { screen.add(id: id, emoji: emoji, at: at) }
        guard takeOn else { return }
        // With no take they rise in the previews only; nothing of that is logged.
        if let recorder = coordinator.recorder, let began = recorder.takeBegan {
            guard RoomFloatRules.inTake(came: at, began: began, paused: recorder.isPaused) else { return }
            if began != takeBegan { (take, takeBegan) = (RoomFloats(), began) }
        }
        take.add(id: id, emoji: emoji, at: at)
    }
}
