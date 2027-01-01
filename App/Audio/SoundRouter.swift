//
//  SoundRouter.swift
//  Greenroom
//
//  The one module that routes every sound (docs/specs/meeting-audio.md, "One router for every sound").
//  Interface: `update(_:)` with the session's facts (re-routes at once), `deliver(_:_:)` with a block from a source,
//  `setPaused` through the facts. Sources never know their sinks and sinks never know their sources: the table comes from
//  `SoundRoutes.routes`, the delivery goes through the `SoundSinkAdapter`s at the seam (Zoom: `ZoomSoundSink`, the take:
//  `RecorderSoundSink`). A block reaches each sink on its route exactly once; a sink that leaves every route is told
//  (`retire`) so it drops what it buffered. `deliver` runs on any audio thread; `update` on the main thread; the table
//  sits behind a lock. Foundation only (the buffer conversion is in SoundRouter+Stage.swift).
//

import Foundation

/// One block of interleaved stereo Float at 48 kHz, its first frame on the host clock; `speaker` is the Zoom user id where there is one.
struct SoundBlock {
    var samples: [Float]
    var time: Double
    var speaker: UInt32 = 0
}

/// The seam: whatever takes sound at the far end. Called on the delivering thread; adapters hop where they need to.
protocol SoundSinkAdapter: AnyObject {
    func deliver(_ block: SoundBlock, to sink: SoundRoutes.Sink)
    /// The sink is on no route any more.
    func retire(_ sink: SoundRoutes.Sink)
}

final class SoundRouter {
    private let lock = NSLock()
    private var table: [SoundRoutes.Source: [SoundRoutes.Sink]] = [:]
    private(set) var facts = SoundRoutes.Facts()
    private var unmixableLogged = false
    /// Counts your shared sound as it is captured, routed or not (`SharedSoundReport`). Set before sound arrives.
    var meter: SharedSoundMeter?
    private let adapters: [SoundRoutes.Sink: SoundSinkAdapter]
    private let log: (String) -> Void

    /// `adapters`: the adapter that takes each sink (one adapter may take several). A sink with none is a hole: its blocks go nowhere.
    init(adapters: [SoundRoutes.Sink: SoundSinkAdapter], log: @escaping (String) -> Void = { _ in }) {
        self.adapters = adapters
        self.log = log
    }

    /// The routes from the facts. Call whenever a fact changes (share delivery or kind, pause, the feed, the take).
    func update(_ new: SoundRoutes.Facts) {
        let next = SoundRoutes.routes(new)
        lock.lock()
        let before = Set(table.values.flatMap { $0 })
        let changed = new != facts
        table = next; facts = new
        lock.unlock()
        guard changed else { return }
        let after = Set(next.values.flatMap { $0 })
        for sink in SoundRoutes.Sink.allCases where before.contains(sink) && !after.contains(sink) {
            adapters[sink]?.retire(sink)
        }
    }

    /// Change one fact in place and re-route.
    func update(_ change: (inout SoundRoutes.Facts) -> Void) {
        lock.lock(); var f = facts; lock.unlock()
        change(&f)
        update(f)
    }

    /// One block from a source, to every sink on its route, once.
    func deliver(_ source: SoundRoutes.Source, _ block: SoundBlock) {
        lock.lock(); let sinks = table[source] ?? []; lock.unlock()
        for sink in sinks { adapters[sink]?.deliver(block, to: sink) }
    }

    /// The sinks a source reaches now (for tests and logs).
    func sinks(for source: SoundRoutes.Source) -> [SoundRoutes.Sink] {
        lock.lock(); defer { lock.unlock() }
        return table[source] ?? []
    }

    /// A capture buffer that could not be turned into samples: said once, in words.
    func noteUnmixable() {
        lock.lock(); let first = !unmixableLogged; unmixableLogged = true; lock.unlock()
        if first { log("The Mac\u{2019}s sound arrived in a format Greenroom cannot mix (not 48 kHz float), so it is left out.") }
    }
}
