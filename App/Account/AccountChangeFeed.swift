//
//  AccountChangeFeed.swift
//  Greenroom
//
//  One server-sent-events stream (`GET /api/account/changes`) while this Mac is signed in (one-truth Phase 3b). It says which topic
//  moved (sessions, trash, plans, connections, devices); this file re-reads the lists that topic owns and nothing else. It
//  reconnects with backoff, checks the versions over plain JSON when the app comes forward, and reconnects at once on a network change
//  or a wake (the first event of a new stream is the snapshot, which is the version check). A new epoch re-reads everything, and
//  so does a safety refresh every 10 minutes. Every decision is in `ChangeFeedRules`.
//
import AppKit
import Combine
import Foundation

extension Notification.Name {
    /// The service says a session this account sees has changed (its sections too): an open editor reads them again.
    static let librarySessionsChanged = Notification.Name("GreenroomLibrarySessionsChanged")
}

@MainActor
final class AccountChangeFeed {
    static let shared = AccountChangeFeed()

    private var seen = ChangeFeedRules.Seen()
    private var streamTask: Task<Void, Never>?
    private var safetyTask: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()
    private var started = false
    private var running: Set<ChangeFeedRules.Refetcher> = []
    private var again: Set<ChangeFeedRules.Refetcher> = []
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 45   // the service sends a heartbeat every 25 s
        c.timeoutIntervalForResource = 20 * 60
        return URLSession(configuration: c)
    }()

    func start() {
        guard !started else { return }
        started = true
        NetworkPathWatch.shared.start()
        AccountStore.shared.$state
            .map { $0.isSignedInValue }.removeDuplicates()
            .sink { [weak self] signedIn in signedIn ? self?.open() : self?.close() }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in Task { await self?.checkVersions() } }.store(in: &bag)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in self?.reopen() }.store(in: &bag)
        NetworkPathWatch.shared.events
            .sink { [weak self] _ in self?.reopen() }.store(in: &bag)
    }

    // MARK: Lifecycle

    private func open() {
        guard streamTask == nil else { return }
        streamTask = Task { [weak self] in await self?.run() }
        safetyTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(ChangeFeedRules.safetyRefresh * 1_000_000_000))
                if Task.isCancelled { break }
                await self?.refetch(Set(ChangeFeedRules.Topic.allCases))
            }
        }
    }

    private func close() {
        streamTask?.cancel(); streamTask = nil
        safetyTask?.cancel(); safetyTask = nil
        seen = ChangeFeedRules.Seen()
    }

    /// The stream is probably dead (the network moved, the Mac woke): start a new one, whose first event is the snapshot.
    private func reopen() {
        guard AccountStore.shared.isSignedIn else { return }
        streamTask?.cancel(); streamTask = nil
        streamTask = Task { [weak self] in await self?.run() }
    }

    private func run() async {
        var attempt = 0
        while !Task.isCancelled, AccountStore.shared.isSignedIn {
            let opened = Date()
            let healthy = await stream()
            if Task.isCancelled { return }
            let openFor = Date().timeIntervalSince(opened)
            attempt = healthy && openFor >= 60 ? 0 : attempt + 1
            let wait = ChangeFeedRules.backoff(attempt: attempt - 1, openFor: healthy ? openFor : 0)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        }
    }

    /// Reads one stream to its end. True when it opened (200).
    private func stream() async -> Bool {
        guard let token = AccountStore.shared.token, let url = URL(string: QuestionsRules.serviceOrigin + ChangeFeedRules.path) else { return false }
        var request = URLRequest(url: url)
        GreenroomServerVersion.add(to: &request)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.greenroomBytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 { AccountStore.shared.serviceRefusedToken(); return false }
            guard status == 200 else { return false }
            var parser = SSEParser()
            var line = [UInt8]()
            for try await byte in bytes {
                if Task.isCancelled { return true }
                if byte == 10 {
                    if line.last == 13 { line.removeLast() }
                    let text = String(decoding: line, as: UTF8.self)
                    line.removeAll(keepingCapacity: true)
                    if let e = parser.feed(text), let event = ChangeFeedRules.decode(name: e.name, data: e.data) { await handle(event) }
                } else {
                    line.append(byte)
                    if line.count > 100_000 { return true }
                }
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: What it says

    private func handle(_ event: ChangeFeedRules.Event) async {
        let stale = ChangeFeedRules.apply(event, to: &seen)
        if !stale.isEmpty { await refetch(stale) }
    }

    /// The JSON form of the same snapshot: the check when the app comes forward.
    func checkVersions() async {
        guard AccountStore.shared.isSignedIn,
              case .ok(let data) = await AccountStore.shared.service.call(ChangeFeedRules.path),
              let snapshot = ChangeFeedRules.decodeSnapshot(data) else { return }
        await handle(.snapshot(snapshot))
    }

    // MARK: Re-reading

    private func refetch(_ topics: Set<ChangeFeedRules.Topic>) async {
        for r in ChangeFeedRules.refetchers(for: topics) { await run(r) }
        if topics.contains(.sessions) { NotificationCenter.default.post(name: .librarySessionsChanged, object: nil) }
    }

    /// One at a time per refetcher; a change that arrives while it runs makes it run once more.
    private func run(_ r: ChangeFeedRules.Refetcher) async {
        guard AccountStore.shared.isSignedIn else { return }
        if running.contains(r) { again.insert(r); return }
        running.insert(r)
        repeat {
            again.remove(r)
            await perform(r)
        } while again.contains(r)
        running.remove(r)
    }

    private func perform(_ r: ChangeFeedRules.Refetcher) async {
        switch r {
        case .library: await LibrarySync.shared.sync()
        case .sharedWithMe: await ShareController.shared.refreshShared(libraryRows: LibraryClient.shared.sharedRows, force: true)
        case .trash: await LibraryClient.shared.refreshTrashed()
        case .plans: await CrewInviteClient.shared.refresh()
        case .connections: await ConnectionsStore.shared.refresh()
        case .shareConnection: await ShareController.shared.refreshConnection()
        case .youtube: await YouTubeConnectionStore.shared.refresh()
        case .devices: break
        }
    }
}
