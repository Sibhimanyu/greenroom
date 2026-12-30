//
//  ExtraMicTaps.swift
//  Greenroom
//
//  The take's extra microphones (docs/specs/multiple-mics.md): one `MicrophoneTap` per enabled device that is not Main,
//  each handing its blocks (48 kHz stereo float, stamped on the host clock like the picture) to a closure that puts
//  them in the take's voice files. Open for the length of a take only. A device that goes away, or is busy when the take
//  begins, is tried again by uid while the take runs (the Main microphone's poll and backoff, `MicRules`); it goes on in
//  the same file, with silence between. The take, the other microphones and Main carry on.
//
import AVFoundation
import Foundation

final class ExtraMicTaps {
    /// A block for one extra microphone: who, interleaved stereo samples, host-clock seconds. Any queue.
    typealias Deliver = (ExtraMicRules.Pick, [Float], Double) -> Void

    private struct Entry {
        let pick: ExtraMicRules.Pick
        let tap: MicrophoneTap
        var link = ExtraMicLink()
    }

    private let lock = NSLock()
    private var taps: [Entry] = []
    private var poll: DispatchSourceTimer?
    private var log: (String) -> Void = { _ in }

    /// Opens a tap for each pick. Never prompts (the main tap's rule). `onLost` is called once for each loss of a
    /// microphone that was recording.
    func start(_ picks: [ExtraMicRules.Pick], deliver: @escaping Deliver, log: @escaping (String) -> Void,
               onLost: @escaping (ExtraMicRules.Pick) -> Void = { _ in }) {
        stop()
        change(to: picks, deliver: deliver, log: log, onLost: onLost)
    }

    /// The list changed while running: a new microphone is opened, one no longer in it is closed, the rest go on.
    func change(to picks: [ExtraMicRules.Pick], deliver: @escaping Deliver, log: @escaping (String) -> Void,
                onLost: @escaping (ExtraMicRules.Pick) -> Void = { _ in }) {
        lock.lock()
        let wanted = Set(picks.map(\.uid))
        let gone = taps.filter { !wanted.contains($0.pick.uid) }
        taps.removeAll { !wanted.contains($0.pick.uid) }
        defer {
            lock.unlock()
            for entry in gone { entry.tap.onSamples = nil; entry.tap.onEvent = nil; entry.tap.stop() }
        }
        self.log = log
        let had = Set(taps.map(\.pick.uid))
        let new = picks.filter { !had.contains($0.uid) }
        if let line = ExtraMicRules.startLine(new) { log(line) }
        for pick in new {
            let tap = MicrophoneTap()
            tap.onSamples = { buffer in
                guard let converted = AudioMixer.floats(from: buffer) else { return }
                deliver(pick, converted.samples, converted.time)
            }
            tap.onEvent = { [weak self, weak tap] event in
                // The system's default moving does not matter to a pinned device; only a loss does.
                guard case .deviceLost = event, let self, let tap else { return }
                let was = self.lock.withLock { () -> Bool in
                    guard let i = self.taps.firstIndex(where: { $0.tap === tap }) else { return false }
                    let was = self.taps[i].link.lost()
                    tap.stop()
                    return was
                }
                if was { log(ExtraMicRules.lostLine(name: pick.name)); onLost(pick) }
            }
            taps.append(Entry(pick: pick, tap: tap))
            open(taps.count - 1)
        }
        guard poll == nil, !taps.isEmpty else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "greenroom.recorder.extramics"))
        timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in self?.retry() }
        poll = timer
        timer.resume()
    }

    /// Under `lock`, so a stop can never be overtaken by a start: both queue on the tap's control queue in this order.
    private func open(_ i: Int) {
        let pick = taps[i].pick, tap = taps[i].tap
        taps[i].link.attempting(now: ProcessInfo.processInfo.systemUptime)
        tap.start(uid: pick.uid, strict: true) { [weak self, weak tap] result in
            guard let self, let tap else { return }
            let (answer, log) = self.lock.withLock { () -> (ExtraMicLink.Answer, (String) -> Void) in
                guard let i = self.taps.firstIndex(where: { $0.tap === tap }) else { return (.none, self.log) }
                return (self.taps[i].link.answered(result), self.log)
            }
            switch answer {
            case .none: break
            case .sayBack: log(ExtraMicRules.backLine(name: pick.name))
            case .sayFailed:
                let why: String
                switch result {
                case .denied: why = "no microphone permission"
                case .noDevice: why = "not connected"
                case .failed(let reason): why = reason
                case .running: return
                }
                log(ExtraMicRules.failedLine(name: pick.name, why: why))
            }
        }
    }

    private func retry() {
        let auth: MicAuth = MicrophoneTap.isAuthorized ? .authorized : .denied
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        for i in taps.indices where taps[i].link.due(auth: auth, now: now) { open(i) }
    }

    func stop() {
        let (old, timer): ([Entry], DispatchSourceTimer?) = lock.withLock {
            let t = taps, p = poll
            taps = []; poll = nil
            return (t, p)
        }
        timer?.cancel()
        for entry in old { entry.tap.onSamples = nil; entry.tap.onEvent = nil; entry.tap.stop() }
    }

    var isRunning: Bool { lock.withLock { !taps.isEmpty } }
}
