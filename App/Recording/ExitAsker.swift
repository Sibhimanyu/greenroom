import Foundation

// ExitAsker: asking before End and Stop (owner, 2026-11-16/17).
//
// End Session, End recording and the REC pill's Stop are asked in place: the button pressed turns into Confirm for a few
// seconds, the island only says what it means. The question is armed by a press, answered by the second press, and
// withdrawn by Esc, a click elsewhere, "Keep going", the timeout, or the session ending some other way. This module owns
// that whole life; callers cross a small interface:
//
//     press(ask, words) -> Bool     the one two-step: false arms it, true is the answering press (the caller ends)
//     arm(ask, words)  disarm()     the REC pill arms by hand; every other ending withdraws the question
//     isArmed(ask)  state           what the surfaces read
//
// The clock and the event monitors are not its to own: they come through `ExitAskHost` (a timer, and a watch for Esc and
// clicks elsewhere). Foundation only, so the tests drive it with a fake host that fires them by hand.

/// `stopTake` ends a Record-mode take and its session (and a Stage session, S14: "End the session?"); `stopStageTake` is
/// Stage's Stop recording, which keeps the session up; `quit` is Quit Greenroom while something is live; `closeWindow` is the Meeting window's close (End / Shrink / Keep, drawn only by the floating card).
enum ExitAsk: Equatable { case end, stopTake, stopRecording, stopStageTake, quit, closeWindow }

/// What an armed question is, for every surface that draws it.
struct ExitAskState: Equatable {
    var ask: ExitAsk
    var words: EndConfirm.Words
    /// When the wait began (drives the button's draining fill).
    var startedAt: Date
    var timeout: TimeInterval
}

@MainActor
protocol ExitAskHost: AnyObject {
    /// The question was armed (a state) or withdrawn (nil).
    func exitAskChanged(_ state: ExitAskState?)
    func exitAskNow() -> Date
    /// Runs `action` after `seconds` on the main actor; the returned closure cancels it.
    func scheduleExitAsk(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> () -> Void
    /// Starts listening for Esc and for a click anywhere but Confirm; `dismiss` is called for each. The returned
    /// closure stops listening.
    func watchForExitDismissal(_ dismiss: @escaping @MainActor () -> Void) -> () -> Void
}

@MainActor
final class ExitAsker {
    /// Weak: a host that is gone makes every call a quiet no-op (a test that drops its host no longer crashes).
    private weak var host: ExitAskHost?
    private(set) var state: ExitAskState?
    /// End's own two-step (App/LiveExitRules.swift): idle, confirming, ending.
    private var confirm = EndConfirm()
    private var cancelTimer: (() -> Void)?
    private var stopWatching: (() -> Void)?
    /// Which arming a dismissal belongs to, so a late check never disarms a newer one.
    private var serial = 0

    init(host: ExitAskHost) { self.host = host }

    /// How long the question waits: the REC pill's is the island's, the others' is End's.
    static func timeout(for ask: ExitAsk) -> TimeInterval {
        ask == .stopRecording ? IslandRules.confirmTimeout : EndConfirm.timeout
    }

    func isArmed(_ ask: ExitAsk) -> Bool { state?.ask == ask }

    /// The one two-step for End and End recording. True when this press is the second: the caller ends. Otherwise it
    /// armed (and every surface shows it armed).
    func press(_ ask: ExitAsk, words: EndConfirm.Words) -> Bool {
        if state?.ask == ask, confirm.press(now: (host?.exitAskNow() ?? Date())) == .end {
            // One click on the confirm button ends it, whatever else is on screen.
            disarm()
            confirm.reset()
            return true
        }
        arm(ask, words: words)
        _ = confirm.press(now: state?.startedAt ?? (host?.exitAskNow() ?? Date()))
        return false
    }

    func arm(_ ask: ExitAsk, words: EndConfirm.Words) {
        disarm()
        let timeout = Self.timeout(for: ask)
        let armed = ExitAskState(ask: ask, words: words, startedAt: (host?.exitAskNow() ?? Date()), timeout: timeout)
        state = armed
        cancelTimer = host?.scheduleExitAsk(after: timeout) { [weak self] in self?.disarm() }
        // Esc keeps going; a click anywhere but Confirm puts End back (owner, 2026-11-17).
        serial += 1
        let mine = serial
        stopWatching = host?.watchForExitDismissal { [weak self] in
            guard let self, self.state != nil, self.serial == mine else { return }
            self.disarm()
        }
        host?.exitAskChanged(armed)
    }

    /// Takes the question away: answered, timed out, Esc, or ended some other way.
    func disarm() {
        cancelTimer?()
        cancelTimer = nil
        stopWatching?()
        stopWatching = nil
        confirm.cancel()
        guard state != nil else { return }
        state = nil
        host?.exitAskChanged(nil)
    }
}
