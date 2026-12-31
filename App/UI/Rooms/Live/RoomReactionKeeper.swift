//
//  RoomReactionKeeper.swift
//  Greenroom Rooms
//
//  Day 28: every reaction and hand of a take, kept beside it (`<take>.reactions.json`), whatever the switches and
//  the chat saving say: the call's emoji by name, the questions page's taps by number, hands up and down. After the
//  take the service's 10-second totals make up what the live way missed. Names stay in that file on this Mac.
//

import Combine
import Foundation

@MainActor final class RoomReactionKeeper {
    private let coordinator: CoordinatorController
    private var listening: Set<AnyCancellable> = []
    private var up: [String] = []
    private var names: [String: String] = [:]
    private var take: Take?
    /// Buckets already counted for an earlier take of this room.
    private var used: Set<Int64> = []

    private struct Take {
        var url: URL
        var folder: URL?
        var began: Date
        var pauses: [(from: Date, to: Date?)] = []

        /// Milliseconds into the file at a moment, and whether that moment was in a pause.
        func place(_ date: Date) -> (ms: Int, paused: Bool) {
            var out: TimeInterval = 0
            var paused = false
            for pause in pauses where pause.from < date {
                let to = min(pause.to ?? date, date)
                out += to.timeIntervalSince(pause.from)
                if pause.to.map({ date < $0 }) ?? true { paused = true }
            }
            return (max(0, Int((date.timeIntervalSince(began) - out) * 1000)), paused)
        }
    }

    /// The open bucket closes by itself within this long of the take's end.
    static let settles: UInt64 = 12

    init(_ coordinator: CoordinatorController, arrivals: AnyPublisher<RoomReactionArrival, Never>) {
        self.coordinator = coordinator
        arrivals.sink { [weak self] in self?.keep($0) }.store(in: &listening)
        coordinator.$isRecording.removeDuplicates().sink { [weak self] on in
            // A turn later: the property has its new value, and the recorder its file.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.recording(on) } }
        }.store(in: &listening)
        coordinator.$isRecordingPaused.removeDuplicates().sink { [weak self] in self?.paused($0) }.store(in: &listening)
    }

    /// The hands up now, in order, and the people they are on. A change during a take is written down.
    func hands(_ now: [String], people: [RoomPerson]) {
        for person in people { names[person.id] = person.name }
        guard now != up else { return }
        let before = up
        up = now
        for id in now where !before.contains(id) { write(glyph: ReactionLogRules.handGlyph, sender: name(id), hand: "up") }
        for id in before where !now.contains(id) { write(glyph: ReactionLogRules.handGlyph, sender: name(id), hand: "down") }
    }

    /// The room has closed.
    func end() {
        finishTake()
        up = []
        names = [:]
        used = []
    }

    private func keep(_ arrival: RoomReactionArrival) {
        if let person = arrival.person {
            write(glyph: arrival.emoji, sender: name(person), count: arrival.count)
        } else {
            write(glyph: arrival.emoji, sender: "", source: ReactionLogRules.page, count: arrival.count)
        }
    }

    private func name(_ id: String) -> String {
        let zoom = coordinator.zoomChatClient
        if id == "you" { return zoom.myName ?? (coordinator.userDisplayName.isEmpty ? NSFullUserName() : coordinator.userDisplayName) }
        if id.hasPrefix("zoom:"), let number = UInt32(id.dropFirst(5)), let found = zoom.participantName(userID: number) { return found }
        return names[id] ?? "Someone"
    }

    private func write(glyph: String, sender: String, source: String = ReactionLogRules.call, hand: String? = nil, count: Int = 1) {
        guard let recorder = coordinator.recorder, recorder.isRecording || recorder.isClipBufferArmed else { return }
        recorder.appendReaction(ReactionLogEntry(id: UUID().uuidString, sender: sender, glyph: glyph, time: Date(),
                                                 positionMs: 0, count: count > 1 ? count : nil, source: source, hand: hand))
    }

    private func recording(_ on: Bool) {
        guard on else { finishTake(); return }
        guard take == nil, let url = coordinator.recorder?.recordingURL else { return }
        take = Take(url: url, folder: coordinator.sessionFolder, began: Date())
    }

    private func paused(_ paused: Bool) {
        if paused {
            take?.pauses.append((Date(), nil))
        } else if let last = take?.pauses.indices.last, take?.pauses[last].to == nil {
            take?.pauses[last].to = Date()
        }
    }

    private func finishTake() {
        guard let done = take else { return }
        take = nil
        let ended = Date()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.settles * 1_000_000_000)
            await CoHostService.shared.pullReactionsNow()
            self?.reconcile(done, ended: ended)
        }
    }

    private func reconcile(_ take: Take, ended: Date) {
        guard let folder = take.folder else { return }
        let file = ReactionsRules.decode(try? Data(contentsOf: folder.appendingPathComponent(ReactionsRules.fileName)))
        let buckets = ReactionLogRules.buckets(file.buckets.map { .init(t: $0.t, counts: $0.counts) },
                                               from: take.began, to: ended, used: used)
        used.formUnion(buckets.map(\.t))
        var entries = ReactionLogStore.load(for: take.url)
        let missing = ReactionLogRules.missing(entries, buckets: buckets)
        guard !missing.isEmpty else { return }
        entries += missing.map { item in
            // Inside the take, whatever the two clocks say of the bucket's start.
            let at = min(max(Date(timeIntervalSince1970: Double(item.t) / 1000), take.began), ended)
            let place = take.place(at)
            return ReactionLogEntry(id: UUID().uuidString, sender: "", glyph: item.glyph, time: at, positionMs: place.ms,
                                    count: item.count, source: ReactionLogRules.page,
                                    paused: place.paused ? true : nil, estimated: true)
        }
        ReactionLogStore.finish(entries.sorted { $0.positionMs < $1.positionMs }, for: take.url)
    }
}
