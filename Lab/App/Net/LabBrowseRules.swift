//
//  LabBrowseRules.swift
//
//  When the Bonjour browse is started afresh and what is seen meanwhile. One long-running browse asks the network less
//  and less often, and a laptop that slept and came back is not found; a new one asks again at once. So a new browse is
//  started on wake, on a network change, when the app comes forward, and every 15 s while a laptop that should be here is
//  not seen. The last results stay while the new browse starts, so nothing blinks; a laptop goes only when the new browse
//  has run a few seconds without it. Pure: the browser and the clock are handed in. Used on the main thread only.
//
import Foundation

/// One browse, from its start to its cancel.
protocol LabBrowseRun: AnyObject {
    func cancel()
}

final class LabBrowse<Item: Equatable> {
    /// How long a new browse has to answer before what it does not see is gone.
    static var settle: TimeInterval { 4 }
    /// Between two new browses while something wanted is not seen.
    static var again: TimeInterval { 15 }

    /// `results`: all this browse sees. `denied`: Local Network access is refused. `failed`: it stopped by itself.
    struct Events {
        var results: ([Item]) -> Void
        var denied: (Bool) -> Void
        var failed: () -> Void
    }

    private let make: (Events) -> LabBrowseRun
    private let key: (Item) -> String
    private let now: () -> Date
    private var run: LabBrowseRun?
    private var started: Date?
    private var generation = 0
    private var fresh: [Item] = []
    private var kept: [Item] = []
    private var broken = false

    /// What is seen.
    private(set) var items: [Item] = []
    /// A browse has only just begun: what it has not seen may still come.
    private(set) var looking = false
    private(set) var denied = false
    /// The ids that ought to be seen.
    var wanted: Set<String> = []
    var onChange: () -> Void = {}

    init(key: @escaping (Item) -> String, now: @escaping () -> Date = Date.init, make: @escaping (Events) -> LabBrowseRun) {
        self.key = key; self.now = now; self.make = make
    }

    /// A new browse. What was seen stays until the new one has had its time.
    func restart() {
        run?.cancel()
        generation += 1
        let mine = generation
        kept = items; fresh = []; broken = false
        started = now(); looking = true
        run = make(Events(
            results: { [weak self] found in
                guard let self, self.generation == mine else { return }
                self.fresh = found
                self.publish()
            },
            denied: { [weak self] refused in
                guard let self, self.generation == mine, self.denied != refused else { return }
                self.denied = refused
                self.onChange()
            },
            failed: { [weak self] in
                guard let self, self.generation == mine else { return }
                self.broken = true
            }))
        onChange()
    }

    func stop() {
        run?.cancel(); run = nil
        generation += 1
        started = nil; looking = false; fresh = []; kept = []; items = []; broken = false
    }

    /// Once a second.
    func tick() {
        guard let started else { return }
        let age = now().timeIntervalSince(started)
        if looking, age >= Self.settle {
            looking = false
            kept = []
            publish(always: true)
        }
        let missing = !wanted.isSubset(of: Set(items.map(key)))
        if (missing || broken), age >= Self.again { restart() }
    }

    private func publish(always: Bool = false) {
        let seen = Set(fresh.map(key))
        let next = fresh + kept.filter { !seen.contains(key($0)) }
        guard always || next != items else { return }
        items = next
        onChange()
    }
}
