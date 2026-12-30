//
//  RoomEnergyLog.swift
//  Greenroom Rooms
//
//  What the app costs the battery, in the session log: watts, share of one processor and wakeups, by what the app was
//  doing (`Energy: call+recording, window front, …`). A line when what it was doing changes after at least a minute,
//  and one every ten minutes while it does not. No timer of its own: it is ticked from the stall watch\u{2019}s look and
//  told of changes by the store. The numbers are macOS\u{2019}s own counters, read only when a line may be written.
//
//  It also says which threads are alive, by whose they are, and what each lot used: what a closed room leaves running
//  uses too little for a `CPU:` line, and only its threads tell it apart.
//

import Foundation

/// The counters of one process since it started.
struct RoomEnergyUse: Equatable {
    var cpu = 0.0       // seconds
    var joules = 0.0    // 0 where macOS does not count it
    var wakeups = 0.0
}

struct RoomEnergySample {
    var app = RoomEnergyUse()
    /// Helper processes by name (the call\u{2019}s screen helper, the web view\u{2019}s).
    var helpers: [String: RoomEnergyUse] = [:]
    var threads: [RoomThreadCost.Used] = []
}

/// What the app is doing, and whether anybody can see it. Both as short fixed words.
struct RoomEnergyState: Equatable {
    var room = false, call = false, sharing = false, recording = false
    enum Window: String { case front, behind, hidden }
    var window = Window.front

    var words: String {
        var doing = [call ? "call" : room ? "room open" : "room list"]
        if sharing { doing.append("sharing") }
        if recording { doing.append("recording") }
        return "\(doing.joined(separator: "+")), window \(window.rawValue)"
    }
}

final class RoomEnergyLog: @unchecked Sendable {   // lock-guarded
    /// A state shorter than this gets no line.
    static let atLeast: TimeInterval = 60
    /// A state that goes on is written this often.
    static let every: TimeInterval = 600

    private let lock = NSLock()
    private let now: () -> TimeInterval
    private let read: () -> RoomEnergySample
    private let log: (String) -> Void
    private var state: RoomEnergyState?
    private var from: (at: TimeInterval, sample: RoomEnergySample)?

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         read: @escaping () -> RoomEnergySample, log: @escaping (String) -> Void) {
        self.now = now
        self.read = read
        self.log = log
    }

    /// Told as often as anybody likes: nothing is read while it is the same.
    func note(_ next: RoomEnergyState) {
        lock.lock(); defer { lock.unlock() }
        guard next != state else { return }
        roll(ifOlderThan: Self.atLeast, orDrop: true)
        state = next
    }

    func tick() {
        lock.lock(); defer { lock.unlock() }
        roll(ifOlderThan: Self.every, orDrop: false)
    }

    /// Writes the stretch that ends here if it was long enough and starts the next. `orDrop`: start the next anyway.
    private func roll(ifOlderThan least: TimeInterval, orDrop: Bool) {
        let at = now()
        let long = from.map { at - $0.at >= least } ?? false
        guard long || orDrop || from == nil else { return }
        let sample = read()
        if long, let from, let state { log(Self.line(state.words, at - from.at, from.sample, sample)) }
        self.from = (at, sample)
    }

    static func line(_ state: String, _ seconds: TimeInterval, _ a: RoomEnergySample, _ b: RoomEnergySample) -> String {
        func cost(_ a: RoomEnergyUse, _ b: RoomEnergyUse) -> String {
            let watts = b.joules > 0 ? String(format: "%.2f W, ", max(0, b.joules - a.joules) / seconds) : ""
            return watts + String(format: "%.1f%% of one processor, %.0f wakeups/s",
                                  max(0, b.cpu - a.cpu) / seconds * 100, max(0, b.wakeups - a.wakeups) / seconds)
        }
        let helpers = b.helpers.keys.sorted().map { "\($0) \(cost(a.helpers[$0] ?? RoomEnergyUse(), b.helpers[$0]!))" }
        return "Energy: \(state), \(String(format: "%.1f", seconds / 60)) min: \(cost(a.app, b.app))"
            + threads(seconds, a.threads, b.threads)
            + (helpers.isEmpty ? "" : ". Helpers: " + helpers.joined(separator: "; "))
    }

    /// `. Threads 41: meeting client (util) 12 (0.2%), main 1`: the most numerous first, the processor only where it shows.
    private static func threads(_ seconds: TimeInterval, _ a: [RoomThreadCost.Used], _ b: [RoomThreadCost.Used]) -> String {
        guard !b.isEmpty else { return "" }
        let was = Dictionary(a.map { ($0.thread, $0.seconds) }, uniquingKeysWith: { a, _ in a })
        var named: [String: (count: Int, spent: Double)] = [:]
        for one in b {
            var sum = named[one.name] ?? (0, 0)
            sum.count += 1
            sum.spent += max(0, one.seconds - (was[one.thread] ?? 0))
            named[one.name] = sum
        }
        let said = named.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map { name, sum in
            let percent = sum.spent / seconds * 100
            return "\(name) \(sum.count)" + (percent >= 0.05 ? String(format: " (%.1f%%)", percent) : "")
        }
        return ". Threads \(b.count): " + said.joined(separator: ", ")
    }
}
