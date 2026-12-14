import Foundation

// RecordCountdown: the count before a recording begins (3, 2, 1, then the tape).
//
// One module owns "a countdown is running", how it is cancelled and what a cancel says. Two flows ask for it (a meeting's
// Record press, Record mode's Get ready) and three things cancel it (the same press again, Esc or Cancel on the island,
// the session ending). The counting, the token that tells a stale run from the current one, and the log line live here;
// the number on screen, the island's "go" beat, the clock and the log come through `RecordCountdownHost`.
//
//     run(announceGo:) -> Bool    counts down; true when it reached zero (at once when the countdown is Off)
//     cancel()                    stops a countdown before zero; says so; nothing is recorded
//     isRunning                   a number is on screen
//
// Foundation only, so the tests drive it with a fake host (a clock that can cancel between ticks).

@MainActor
protocol RecordCountdownHost: AnyObject {
    /// The setting: Off (0), 3, 5 or 10.
    var countdownSeconds: Int { get }
    /// The number on screen; nil takes it away.
    func showCountdown(_ remaining: Int?)
    /// "Recording" on the island for a beat, then it retracts.
    func announceGo()
    func log(_ line: String)
    /// One second passes.
    func waitOneSecond() async
}

@MainActor
final class RecordCountdown {
    /// Weak: a host that is gone ends a countdown (cancelled) and every call is a quiet no-op.
    private weak var host: RecordCountdownHost?
    private var token: UUID?
    /// The number on screen now; nil when none is.
    private(set) var shown: Int?

    init(host: RecordCountdownHost) { self.host = host }

    var isRunning: Bool { shown != nil }

    /// Counts down on screen, then returns true; false when it was cancelled (Esc, Cancel, the start shortcut again,
    /// or the session ending). Returns at once with true when the countdown is Off.
    func run(announceGo: Bool = true) async -> Bool {
        guard let host else { return false }
        let seconds = host.countdownSeconds
        guard seconds > 0 else { return true }
        let mine = UUID()
        token = mine
        for case .tick(let remaining) in IslandRules.countdownSequence(seconds: seconds) {
            guard token == mine else { return false }
            show(remaining)
            await host.waitOneSecond()
            guard self.host != nil else { show(nil); return false }
        }
        let finished = token == mine
        if finished {
            token = nil
            if announceGo { host.announceGo() }
        }
        show(nil)
        return finished
    }

    /// Stops a countdown before it reaches zero. Nothing is recorded.
    func cancel() {
        guard shown != nil else { return }
        token = nil
        show(nil)
        host?.log("Recording cancelled during the countdown.")
    }

    private func show(_ remaining: Int?) {
        shown = remaining
        host?.showCountdown(remaining)
    }
}
