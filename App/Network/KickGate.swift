//
//  KickGate.swift
//  Greenroom
//
//  The waiting half of `NetworkKick` (docs/specs/stage-mode.md S18.2), with no Combine and no network types so the test
//  target compiles it as it is. One connection loop waits in one place at a time: a nap or a cancellable call. `kick()` ends
//  that wait early, or, when nothing is waiting, is kept for the next wait. Each wait has an id, and only the wait that still
//  owns the slot clears it, so a loop that is late to wake never wipes the slot of the one after it.
//
import Foundation

@MainActor
final class KickGate {
    private final class Flag { var kicked = false }
    private struct Wait { let id: Int; let flag: Flag; let cancel: () -> Void }

    private var current: Wait?
    private var pending = false
    private var lastID = 0

    /// The network changed: end the wait that is going on, or remember it for the next one.
    func kick() {
        if let current { current.flag.kicked = true; current.cancel() } else { pending = true }
    }

    /// The owner is done: whatever waits is cut (not as a kick) and no kick is kept.
    func detach() {
        current?.cancel(); current = nil; pending = false
    }

    var hasPendingKick: Bool { pending }

    /// Waits `seconds`. True when a kick woke it early (the caller starts its backoff again).
    func nap(_ seconds: TimeInterval) async -> Bool {
        if pending { pending = false; return true }
        let t = Task { try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1e9)) }
        let (id, flag) = begin { t.cancel() }
        await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
        finish(id)
        return flag.kicked && !Task.isCancelled
    }

    /// Runs `body` so a kick can cut it. `kicked` is true when a kick cut it. A kick that arrived while nothing waited is
    /// taken here: `body` does not run, and the result is nil with the kick consumed (the caller goes round again at once).
    func interruptible<T>(_ body: @escaping @MainActor () async -> T) async -> (value: T?, kicked: Bool) {
        if pending { pending = false; return (nil, true) }
        let t = Task { await body() }
        let (id, flag) = begin { t.cancel() }
        let value = await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
        finish(id)
        return (value, flag.kicked && !Task.isCancelled)
    }

    private func begin(_ cancel: @escaping () -> Void) -> (Int, Flag) {
        lastID += 1
        let flag = Flag()
        current = Wait(id: lastID, flag: flag, cancel: cancel)
        return (lastID, flag)
    }

    private func finish(_ id: Int) {
        if current?.id == id { current = nil }
    }
}
