//
//  LabAudioIO.swift
//
//  Sound in the control room: the monitor mix (testers out loud on this Mac's speakers, one mute per device) and the
//  talk button's microphone (docs/specs/lab.md R24).
//
//  The monitor is NOT Greenroom's `AudioMixer`: that one folds a fixed set of sources (microphone, system sound,
//  meeting, share) into the ONE stream a recording has. A monitor needs one gain per device, so each device gets its
//  own `AVAudioPlayerNode` into the engine's mixer, and muting is that player's volume. Blocks reach it as the same
//  48 kHz mono floats everything else in Lab uses.
//
//  The talk microphone is Greenroom's `MicrophoneTap` (it never prompts; Lab asks for permission in words first), with
//  `AudioMixer.floats(from:)` and `TakeVoices.mono` for the conversion. It opens when the button is pressed and closes
//  shortly after it is released, so the mic indicator is not on all session.
//
import AVFoundation
import Foundation

final class LabMonitorMix {
    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    private var players: [String: AVAudioPlayerNode] = [:]
    private var muted: [String: Bool] = [:]
    private var pending: [String: Int] = [:]
    private let lock = NSLock()
    /// Blocks waiting in a player: past this the monitor is behind and drops, so it never lags the room.
    private static let maxPending = 12

    /// Listening to a tester is their voice and what their Mac plays.
    func setMuted(_ isMuted: Bool, device: String) {
        for key in [device, Self.soundKey(device)] {
            lock.lock(); muted[key] = isMuted; let player = players[key]; lock.unlock()
            player?.volume = LabAudioRules.monitorGain(muted: isMuted)
        }
    }

    /// The player of a device's own sound, beside its voice's.
    static func soundKey(_ device: String) -> String { device + "#sound" }

    func play(_ samples: [Float], device: String) {
        lock.lock()
        if muted[device] ?? true { lock.unlock(); return }
        let player = playerLocked(for: device)
        let behind = (pending[device] ?? 0) >= Self.maxPending
        if !behind { pending[device, default: 0] += 1 }
        lock.unlock()
        guard let player, !behind, !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        player.scheduleBuffer(buffer) { [weak self] in
            self?.lock.lock(); self?.pending[device, default: 1] -= 1; self?.lock.unlock()
        }
        if !player.isPlaying { player.play() }
    }

    private func playerLocked(for device: String) -> AVAudioPlayerNode? {
        if let p = players[device] { return p }
        let p = AVAudioPlayerNode()
        engine.attach(p)
        engine.connect(p, to: engine.mainMixerNode, format: format)
        p.volume = LabAudioRules.monitorGain(muted: muted[device] ?? true)
        players[device] = p
        if !engine.isRunning { try? engine.start() }
        return p
    }

    func stop() {
        lock.lock()
        let all = players.values
        players = [:]; pending = [:]
        lock.unlock()
        for p in all { p.stop(); engine.detach(p) }
        if engine.isRunning { engine.stop() }
    }
}

final class LabTalkMic: LabTalkMicSource {
    /// Mono 48 kHz floats and the host-clock second of the first one, on the tap's own queue.
    var onBlock: (([Float], Double) -> Void)?
    var onProblem: ((String) -> Void)?

    private let tap = MicrophoneTap()
    private let lock = NSLock()
    private var running = false
    private var closing: DispatchWorkItem?
    private static let lingerSeconds = 1.5

    /// Opens the microphone (asking for permission the first time).
    func begin() {
        lock.lock(); closing?.cancel(); closing = nil; let already = running; running = true; lock.unlock()
        if already { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: open()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
                if ok { self?.open() } else { self?.fail(LabMicCapture.deniedMessage) }
            }
        default: fail(LabMicCapture.deniedMessage)
        }
    }

    /// Closes the microphone a moment after the button is released.
    func end() {
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.running = false; self.closing = nil; self.lock.unlock()
            self.tap.stop()
        }
        lock.lock(); closing?.cancel(); closing = item; lock.unlock()
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.lingerSeconds, execute: item)
    }

    private func open() {
        // The permission question can outlast the press: then there is nothing to open for.
        lock.lock(); let wanted = running; lock.unlock()
        guard wanted else { return }
        tap.onSamples = { [weak self] buffer in
            guard let self, let block = AudioMixer.floats(from: buffer) else { return }
            self.onBlock?(TakeVoices.mono(block.samples), block.time)
        }
        tap.start(uid: "") { [weak self] outcome in
            switch outcome {
            case .running: break
            case .denied: self?.fail(LabMicCapture.deniedMessage)
            case .noDevice: self?.fail("This Mac has no microphone to talk with.")
            case .failed(let why): self?.fail("The microphone could not start: \(why)")
            }
        }
    }

    private func fail(_ text: String) {
        lock.lock(); running = false; lock.unlock()
        onProblem?(text)
    }
}
