//
//  OwnMicReader.swift
//  Greenroom
//
//  The microphone as the shared sound's route reads it (`ZoomOwnSoundRoute`), 48 kHz interleaved stereo Float. Everyday
//  Greenroom reads it plain. A room reads it through Apple's voice processing (`VoiceHub`), so the speakers' sound (the
//  video you share, the others) is not sent back; if that cannot start, it reads it plain.
//

import Foundation

protocol OwnMicReading: AnyObject {
    /// Set before `start`.
    var onBlock: ([Float]) -> Void { get set }
    var onLost: (String) -> Void { get set }
    /// The Mac's own input moved to another device (R105.6).
    var onInputMoved: () -> Void { get set }
    /// `completion(true, the device's name)` once it runs, or `(false, why)`.
    func start(uid: String, completion: @escaping (Bool, String) -> Void)
    func stop()
}

final class PlainMicReader: OwnMicReading {
    var onBlock: ([Float]) -> Void = { _ in }
    var onLost: (String) -> Void = { _ in }
    var onInputMoved: () -> Void = {}
    private let tap = MicrophoneTap()

    func start(uid: String, completion: @escaping (Bool, String) -> Void) {
        tap.onSamples = { [weak self] buffer in
            if let mic = AudioMixer.floats(from: buffer) { self?.onBlock(mic.samples) }
        }
        tap.onEvent = { [weak self] event in
            switch event {
            case .deviceLost(let why): self?.onLost(why)
            case .defaultInputChanged: self?.onInputMoved()
            }
        }
        tap.start(uid: uid) { outcome in
            if case .running(let name) = outcome { completion(true, name) } else { completion(false, "\(outcome)") }
        }
    }

    func stop() { tap.stop() }
}

final class CleanedMicReader: OwnMicReading, @unchecked Sendable {
    /// Voice processing that has given no sound by now is not coming.
    static let patience: TimeInterval = 1.5

    var onBlock: ([Float]) -> Void = { _ in }
    var onLost: (String) -> Void = { _ in }
    var onInputMoved: () -> Void = {}
    private let lock = NSLock()
    private var answer: ((Bool, String) -> Void)?
    private var stopped = false
    private var seat: VoiceSeat?
    private var plain: PlainMicReader?

    /// The first of the two ends the wait: sound, or the patience.
    private func takeAnswer() -> ((Bool, String) -> Void)? {
        lock.withLock { defer { answer = nil }; return answer }
    }

    func start(uid: String, completion: @escaping (Bool, String) -> Void) {
        lock.withLock { answer = completion }
        DispatchQueue.main.async { [self] in
            guard !lock.withLock({ stopped }) else { return }
            guard MicrophoneTap.isAuthorized else { return fallBack(uid, "no permission yet") }
            let made = VoiceHub.shared.seat(microphone: uid)
            made.onVoice = { [weak self] samples in
                guard let self else { return }
                if let first = self.takeAnswer() { first(true, "the microphone, speakers\u{2019} sound taken out") }
                self.onBlock(GuestLinkRules.stereo(samples))
            }
            made.onLost = { [weak self] in self?.onLost("voice processing stopped") }
            seat = made
            // Off the main thread: starting voice processing held it for over a second at Share.
            let asked = ProcessInfo.processInfo.systemUptime
            made.start { [weak self] error in
                let took = Int(((ProcessInfo.processInfo.systemUptime - asked) * 1000).rounded())
                ZoomShareSender.log("Shared sound in the microphone: voice processing \(error == nil ? "started" : "failed") after \(took) ms, off the main thread.")
                // Stopped while it started: `stop` has already given up the seat.
                guard let self, !self.lock.withLock({ self.stopped }) else { return }
                if let error { return self.fallBack(uid, error.localizedDescription) }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
                    guard let self, self.lock.withLock({ self.answer != nil && !self.stopped }) else { return }
                    self.fallBack(uid, "no sound came")
                }
            }
        }
    }

    /// Main thread.
    private func fallBack(_ uid: String, _ why: String) {
        // The answer first: a first block in flight must not call it running with the reader gone.
        guard let completion = takeAnswer() else { return }
        seat?.onVoice = nil
        seat?.stop()
        seat = nil
        ZoomShareSender.log("Shared sound in the microphone: voice processing did not start (\(why)); reading the plain microphone.")
        let made = PlainMicReader()
        made.onBlock = onBlock
        made.onLost = onLost
        made.onInputMoved = onInputMoved
        plain = made
        made.start(uid: uid, completion: completion)
    }

    func stop() {
        lock.withLock { stopped = true; answer = nil }
        let leave = { [self] in
            seat?.onVoice = nil
            seat?.stop()
            seat = nil
            plain?.stop()
            plain = nil
        }
        if Thread.isMainThread { leave() } else { DispatchQueue.main.async(execute: leave) }
    }
}
