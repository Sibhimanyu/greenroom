//
//  LabTalk.swift
//
//  Push to talk, from the microphone to the devices: a press says `talk.on` to each device talked to and opens this
//  Mac's microphone; each block is encoded to Opus and sent to the same devices until the release.
//
import Foundation

/// The talk button's microphone (`LabTalkMic`); the protocol lets tests speak without one.
protocol LabTalkMicSource: AnyObject {
    /// Mono 48 kHz floats and the host-clock second of the first one, on the microphone's own queue.
    var onBlock: (([Float], Double) -> Void)? { get set }
    /// The microphone cannot be used (the sentence says why), on any queue.
    var onProblem: ((String) -> Void)? { get set }
    func begin()
    func end()
    /// Makes ready what can be without opening the microphone.
    func prepare()
}

extension LabTalkMicSource {
    func prepare() {}
}

final class LabTalkSender {
    /// Every microphone block, talking or not (the take records the control room's voice from this).
    var onVoice: (([Float], Double) -> Void)?

    private let mic: LabTalkMicSource
    private let encoder: LabTalkEncoder
    private let lock = NSLock()
    private var targets: [LabAgentConnection] = []
    private let tally = LabTally("talk encode")

    init(mic: LabTalkMicSource, encoder: LabTalkEncoder) {
        self.mic = mic
        self.encoder = encoder
        mic.onBlock = { [weak self] samples, start in self?.block(samples, start: start) }
    }

    func prepare() { mic.prepare() }

    func begin(to connections: [LabAgentConnection]) {
        lock.lock()
        encoder.reset()
        targets = connections
        for c in targets { c.send(.talk(on: true)) }
        lock.unlock()
        mic.begin()
    }

    func end() {
        lock.lock()
        for c in targets { c.send(.talk(on: false)) }
        targets = []
        lock.unlock()
        tally.flush()
        mic.end()
    }

    /// One machine drops out of a talk that goes on for the others.
    func drop(_ deviceID: String) {
        lock.lock()
        for c in targets where c.deviceID == deviceID { c.send(.talk(on: false)) }
        targets.removeAll { $0.deviceID == deviceID }
        lock.unlock()
    }

    private func block(_ samples: [Float], start: Double) {
        lock.lock()
        if !targets.isEmpty {
            for packet in encoder.encode(samples, hostStart: start) {
                tally.add("packets")
                for c in targets { c.send(.talkAudio(packet)) }
            }
        }
        lock.unlock()
        onVoice?(samples, start)
    }
}
