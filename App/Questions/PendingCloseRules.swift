//
//  PendingCloseRules.swift
//  Greenroom
//
//  End session is delivered (live safety LS7). A room's close that has not been confirmed, with the account's saved-ended
//  record when that did not go through either, is kept and tried again: with growing waits, when the network returns and at
//  launch, until the service says 2xx, 404 or 410, and for 24 hours at most. It holds a host key, so it is kept in the
//  Keychain (`SecretStore`). The calls themselves are passed in (`QuestionsService` wires them), so a test runs the queue
//  with no network and no Keychain.
//
import Foundation

enum PendingCloseRules {
    /// The account's record of an ended session, as `LibraryClient.saveEnded` takes it.
    struct Save: Codable, Equatable {
        var title: String
        var started: Date
        var ended: Date
        var crew: [[String]]
        /// The recording facts as JSON; left out when very large.
        var recording: String?
        var session: String?
        /// Whose account it goes to: never saved into another.
        var account: String
    }

    struct Item: Codable, Equatable {
        var code: String
        var hostKey: String
        var at: Date
        var closed = false
        var save: Save?
        /// Why it closed, when that is not an end: said again with every try.
        var reason: String?
        var done: Bool { closed && save == nil }
    }

    static let storeKey = "pendingSessionCloses"
    static let maxAge: TimeInterval = 24 * 3600
    static let maxItems = 5
    static let maxRecordingBytes = 16_000
    static let delays: [TimeInterval] = [2, 5, 15, 60, 300]

    static func delay(attempt: Int) -> TimeInterval { delays[min(max(0, attempt), delays.count - 1)] }

    /// Gone for good: closed now, or a room the service no longer has.
    static func closeSettled(status: Int?) -> Bool {
        guard let status else { return false }
        return (200..<300).contains(status) || status == 404 || status == 410
    }

    static func alive(_ items: [Item], now: Date) -> [Item] {
        items.filter { !$0.done && now.timeIntervalSince($0.at) < maxAge }
    }

    static func adding(_ item: Item, to items: [Item]) -> [Item] {
        Array((items.filter { $0.code != item.code } + [item]).suffix(maxItems))
    }

    static func recordingText(_ facts: [String: Any]?) -> String? {
        guard let facts, JSONSerialization.isValidJSONObject(facts), let data = try? JSONSerialization.data(withJSONObject: facts),
              data.count <= maxRecordingBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func recordingFacts(_ text: String?) -> [String: Any]? {
        text.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
    }

    static func encode(_ items: [Item]) -> String {
        guard !items.isEmpty, let data = try? JSONEncoder().encode(items) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func decode(_ text: String?) -> [Item] {
        text.flatMap { try? JSONDecoder().decode([Item].self, from: Data($0.utf8)) } ?? []
    }
}

@MainActor
final class PendingCloseQueue {
    typealias Item = PendingCloseRules.Item

    private(set) var items: [Item]
    private let write: (String) -> Void
    private let close: (Item) async -> Int?
    private let save: (Item) async -> Bool
    private let now: () -> Date
    private let wait: (TimeInterval) async -> Void
    private var loop: Task<Void, Never>?

    init(stored: String?, write: @escaping (String) -> Void, close: @escaping (Item) async -> Int?, save: @escaping (Item) async -> Bool,
         now: @escaping () -> Date = Date.init, wait: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) {
        items = PendingCloseRules.decode(stored)
        self.write = write; self.close = close; self.save = save; self.now = now; self.wait = wait
    }

    /// Kept before the first try, so a quit or a crash in the middle still closes the room.
    func add(_ item: Item) { set(PendingCloseRules.adding(item, to: items)) }

    /// What the first try (the usual End session path) got through.
    func report(code: String, closeStatus: Int?, saved: Bool) {
        update(code) { item in
            if PendingCloseRules.closeSettled(status: closeStatus) { item.closed = true }
            if saved { item.save = nil }
        }
        resume()
    }

    /// One try of everything waiting: the record first (the service still knows the room), then the close.
    func pass() async {
        set(PendingCloseRules.alive(items, now: now()))
        for item in items {
            let saved = item.save == nil ? false : await save(item)
            let status = item.closed ? nil : await close(item)
            update(item.code) { now in
                if saved { now.save = nil }
                if PendingCloseRules.closeSettled(status: status) { now.closed = true }
            }
        }
    }

    /// Tries again with growing waits while anything is left.
    func resume() {
        guard loop == nil, !items.isEmpty else { return }
        loop = Task { [weak self] in
            var attempt = 0
            while let self, !self.items.isEmpty {
                await self.wait(PendingCloseRules.delay(attempt: attempt))
                if Task.isCancelled { return }
                attempt += 1
                await self.pass()
            }
            self?.loop = nil
        }
    }

    /// The network is back, or the app has just opened: now, and the waits start short again.
    func kick() async {
        loop?.cancel(); loop = nil
        await pass()
        resume()
    }

    private func update(_ code: String, _ change: (inout Item) -> Void) {
        guard let i = items.firstIndex(where: { $0.code == code }) else { return }
        var next = items
        change(&next[i])
        set(PendingCloseRules.alive(next, now: now()))
    }

    private func set(_ new: [Item]) {
        guard new != items else { return }
        items = new
        write(PendingCloseRules.encode(new))
    }
}
