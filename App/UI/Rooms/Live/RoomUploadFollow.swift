//
//  RoomUploadFollow.swift
//  Greenroom Rooms
//
//  The uploads to your cloud, as the title bar shows them (`RoomUploadRules`): the app's own jobs, and the ones that
//  are about to start by themselves. It asks for nothing and starts nothing.
//

import Combine
import SwiftUI

@MainActor final class RoomUploadFollow: ObservableObject {
    @Published private(set) var shown: RoomUpload?
    private let opened = Date()
    private var bag: Set<AnyCancellable> = []
    private var sharing: AnyCancellable?
    private var leaves: Timer?

    init() {
        JobCenter.shared.$items.map { _ in () }
            .throttle(for: .milliseconds(300), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.read() }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: .shareControllerLoaded).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.followSharing() }
            .store(in: &bag)
        followSharing()
    }

    var value: RoomsUpload {
        RoomsUpload(shown: shown, tryAgain: { JobCenter.shared.retry($0) }, dismiss: { JobCenter.shared.dismiss($0) })
    }

    private func followSharing() {
        guard sharing == nil, let share = ShareController.loaded else { return }
        sharing = share.$autoPending.combineLatest(share.$shareProblems).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.read() }
        read()
    }

    private func read() {
        let jobs = JobCenter.shared.items.filter { $0.kind == .cloudUpload }
        var facts = jobs.map { job in
            RoomUploadRules.Fact(id: job.id, title: job.title, state: Self.state(job.state), fraction: job.progress,
                                 reason: job.detail, finished: job.finishedAt)
        }
        if let share = ShareController.loaded {
            for path in share.autoPending.sorted() {
                let id = ShareController.jobID(path)
                guard !jobs.contains(where: { $0.id == id && $0.isActive }) else { continue }
                facts.removeAll { $0.id == id }
                facts.append(.init(id: id, title: URL(fileURLWithPath: path).lastPathComponent, state: .starting,
                                   reason: share.shareProblems[path]))
            }
        }
        let now = Date()
        let next = RoomUploadRules.shown(facts, now: now, opened: opened)
        if next != shown { shown = next }
        leaves?.invalidate()
        leaves = nil
        // "Uploaded" goes by itself.
        if next?.stage == .done {
            leaves = Timer.scheduledTimer(withTimeInterval: RoomUploadRules.doneStays / 4, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.read() }
            }
        }
    }

    private static func state(_ state: JobState) -> RoomUploadRules.Fact.State {
        switch state {
        case .queued: return .queued
        case .running: return .running
        case .paused: return .paused
        case .failed: return .failed
        case .done: return .done
        }
    }
}

/// Puts the upload where the title bar finds it; only this is drawn again as it counts.
struct RoomUploadHost: ViewModifier {
    @StateObject private var follow = RoomUploadFollow()
    func body(content: Content) -> some View { content.environment(\.roomsUpload, follow.value) }
}
