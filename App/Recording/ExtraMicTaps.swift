//
//  ExtraMicTaps.swift
//  Greenroom
//
//  The take's extra microphones (docs/specs/multiple-mics.md): one `MicrophoneTap` per enabled device that is not Main,
//  each handing its blocks (48 kHz stereo float, stamped on the host clock like the picture) to a closure that puts
//  them in the take's voice files. Open for the length of a take only. A device that goes away ends its track and nothing
//  else: the take, the other microphones and Main carry on.
//
import AVFoundation
import Foundation

final class ExtraMicTaps {
    /// A block for one extra microphone: who, interleaved stereo samples, host-clock seconds. Any queue.
    typealias Deliver = (ExtraMicRules.Pick, [Float], Double) -> Void

    private let lock = NSLock()
    private var taps: [(pick: ExtraMicRules.Pick, tap: MicrophoneTap)] = []

    /// Opens a tap for each pick. Never prompts (the main tap's rule); a refusal is logged and that track is left out.
    func start(_ picks: [ExtraMicRules.Pick], deliver: @escaping Deliver, log: @escaping (String) -> Void) {
        stop()
        guard !picks.isEmpty else { return }
        if let line = ExtraMicRules.startLine(picks) { log(line) }
        for pick in picks {
            let tap = MicrophoneTap()
            tap.onSamples = { buffer in
                guard let converted = AudioMixer.floats(from: buffer) else { return }
                deliver(pick, converted.samples, converted.time)
            }
            tap.onEvent = { event in
                // The system's default moving does not matter to a pinned device; only a loss does.
                if case .deviceLost = event { log(ExtraMicRules.lostLine(name: pick.name)) }
            }
            lock.withLock { taps.append((pick, tap)) }
            tap.start(uid: pick.uid, strict: true) { [weak tap] result in
                guard let tap else { return }
                switch result {
                case .running: break
                case .denied: log(ExtraMicRules.failedLine(name: pick.name, why: "no microphone permission")); tap.stop()
                case .noDevice: log(ExtraMicRules.failedLine(name: pick.name, why: "not connected")); tap.stop()
                case .failed(let why): log(ExtraMicRules.failedLine(name: pick.name, why: why)); tap.stop()
                }
            }
        }
    }

    func stop() {
        let old: [(pick: ExtraMicRules.Pick, tap: MicrophoneTap)] = lock.withLock {
            let t = taps; taps = []; return t
        }
        for entry in old { entry.tap.onSamples = nil; entry.tap.onEvent = nil; entry.tap.stop() }
    }

    var isRunning: Bool { lock.withLock { !taps.isEmpty } }
}
