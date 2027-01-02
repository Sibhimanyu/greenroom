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
    /// Samples waiting in each player.
    private var pending: [String: Int] = [:]
    private var queues: [String: LabLiveQueue] = [:]
    /// Since the last line in the log.
    private var counts: [String: (skipped: Int, trimmed: Int, dropped: Int, said: TimeInterval)] = [:]
    private var delays: [String: Int] = [:]
    private var buffers: [String: Int] = [:]
    /// This Mac's output delay, asked again with each line in the log. Tests give their own.
    var outputLatency: () -> Double? = { LabSoundOutput.latencyMs() }
    /// When each player last finished a buffer: a full queue that has not moved for a while is a stalled player, not lag.
    private var lastDrained: [String: TimeInterval] = [:]
    private var configObserver: NSObjectProtocol?
    private let lock = NSLock()
    private let tally = LabTally("playback")
    /// The engine stops itself when the Mac's output changes; the next block starts it again.
    private var startFailed = false
    /// A full queue with no buffer finished for this long means the player stopped (the engine restarted when the output
    /// or the talk microphone changed): start it over instead of dropping everything for ever.
    static let stallSeconds: TimeInterval = 0.6

    init() {
        // The engine stops itself and its players when the Mac's audio set-up changes; what they held never finishes.
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.lock.lock(); self.pending = [:]; self.lastDrained = [:]; self.lock.unlock()
            LabLog.log("playback: audio set-up changed, output=\(LabLog.outputDeviceName()); starting over")
        }
    }

    deinit { if let configObserver { NotificationCenter.default.removeObserver(configObserver) } }

    /// Buffers handed to a player, and the mix's own volume (tests play silently).
    private(set) var scheduled = 0
    var outputVolume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    /// Listening to a tester is their voice and what their Mac plays.
    func setMuted(_ isMuted: Bool, device: String) {
        for key in [device, Self.soundKey(device)] {
            lock.lock(); muted[key] = isMuted; let player = players[key]; lock.unlock()
            player?.volume = LabAudioRules.monitorGain(muted: isMuted)
        }
    }

    /// The player of a device's own sound, beside its voice's.
    static func soundKey(_ device: String) -> String { device + "#sound" }

    /// `captured` is when the laptop heard the block's first sample, on this Mac's clock, for the log's numbers.
    func play(_ block: [Float], device: String, captured: Double? = nil) {
        // This Mac's microphone and sound are in the same room as these speakers (R54).
        if LabThisMac.isOwnAudio(device) { return }
        var samples = block
        lock.lock()
        if muted[device] ?? true || samples.isEmpty { lock.unlock(); return }
        let player = playerLocked(for: device)
        let now = ProcessInfo.processInfo.systemUptime
        var queuedMs = Double(pending[device] ?? 0) / 48
        var stalled = false
        if queuedMs >= LabLiveQueue.limit,
           LabAudioRules.isStalled(engineRunning: engine.isRunning, playerPlaying: player?.isPlaying ?? false,
                                   sinceDrain: now - (lastDrained[device] ?? 0), limit: Self.stallSeconds) {
            pending[device] = 0; lastDrained[device] = now; queuedMs = 0; stalled = true
        }
        let silent = !samples.contains { abs($0) >= VoiceRules.silencePeak }
        var queue = queues[device] ?? LabLiveQueue()
        let act = queue.arrive(queuedMs: queuedMs, blockMs: Double(samples.count) / 48, silent: silent,
                               drySince: lastDrained[device].map { now - $0 } ?? 0, now: now)
        queues[device] = queue
        buffers[device] = Int(queuedMs.rounded())
        var count = counts[device] ?? (0, 0, 0, now)
        var play = true
        switch act {
        case .play: break
        case .skip: play = false; count.skipped += 1
        case .drop: play = false; count.dropped += 1
        case .trim(let ms): samples = LabLiveQueue.shortened(samples, by: Int(ms * 48)); count.trimmed += 1
        }
        var said: (skipped: Int, trimmed: Int, dropped: Int)?
        if now - count.said >= Self.logEvery { said = (count.skipped, count.trimmed, count.dropped); count = (0, 0, 0, now) }
        counts[device] = count
        if play {
            if (pending[device] ?? 0) == 0 { lastDrained[device] = now }    // an idle player starts its clock now
            pending[device, default: 0] += samples.count
        }
        lock.unlock()
        if let said {
            let arrive = captured.map { (LabTakeClock.hostNow() - $0) * 1000 }
            let output = outputLatency()
            lock.lock(); delays[device] = LabSoundDelayRules.total(arriveMs: arrive, queueMs: queuedMs, outputMs: output); lock.unlock()
            LabLog.log(LabSoundDelayRules.line(arriveMs: arrive, queueMs: queuedMs, outputMs: output,
                                               skipped: said.skipped, trimmed: said.trimmed, dropped: said.dropped))
        }
        if stalled {
            tally.add("restartedStalled")
            player?.stop()          // forgets the buffers that will never finish
        }
        let length = samples.count
        guard let player, play,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)),
              let channel = buffer.floatChannelData?[0] else { return }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: length) }
        buffer.frameLength = AVAudioFrameCount(length)
        guard startEngine() else { tally.add("droppedNoEngine"); lock.lock(); pending[device, default: length] -= length; lock.unlock(); return }
        player.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pending[device] = max(0, (self.pending[device] ?? length) - length)
            self.lastDrained[device] = ProcessInfo.processInfo.systemUptime
            self.lock.unlock()
        }
        lock.lock(); scheduled += 1; lock.unlock()
        tally.add("buffers")
        if !player.isPlaying { player.play() }
    }

    /// What waits to be played of a laptop's voice, as last measured.
    func bufferMs(device: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return buffers[device]
    }

    /// Mouth to ear for a laptop's voice, as last measured.
    func delayMs(device: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return delays[device]
    }

    private static let logEvery: TimeInterval = 5

    private func playerLocked(for device: String) -> AVAudioPlayerNode? {
        if let p = players[device] { return p }
        let p = AVAudioPlayerNode()
        engine.attach(p)
        engine.connect(p, to: engine.mainMixerNode, format: format)
        p.volume = LabAudioRules.monitorGain(muted: muted[device] ?? true)
        players[device] = p
        return p
    }

    private func startEngine() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if engine.isRunning { return true }
        do {
            try engine.start()
            // A stopped engine's players stop with it, and what they held is gone.
            pending = [:]
            lastDrained = [:]
            startFailed = false
            LabLog.log("playback engine started, output=\(LabLog.outputDeviceName()) volume=\(engine.mainMixerNode.outputVolume)")
        } catch {
            if !startFailed { LabLog.log("playback engine failed to start: \(error), output=\(LabLog.outputDeviceName())") }
            startFailed = true
        }
        return engine.isRunning
    }

    func stop() {
        lock.lock()
        let all = players.values
        players = [:]; pending = [:]; queues = [:]; counts = [:]; delays = [:]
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
    private let tally = LabTally("talk mic")
    private var heard = false
    /// The press, for the log's numbers.
    private var pressed: Double = 0
    private static let lingerSeconds = 1.5

    /// Everything short of opening the microphone, so that a press only has to start it. It records nothing and lights
    /// nothing; without permission it does nothing, and never asks.
    func prepare() {
        lock.lock(); let busy = running; lock.unlock()
        if !busy { tap.prepare() }
    }

    private func sincePress() -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((LabTakeClock.hostNow() - pressed) * 1000)
    }

    /// Opens the microphone (asking for permission the first time).
    func begin() {
        lock.lock(); closing?.cancel(); closing = nil; let already = running; running = true; if !already { pressed = LabTakeClock.hostNow() }; lock.unlock()
        if already { return }
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        LabLog.log("talk mic: authorization=\(["notDetermined", "restricted", "denied", "authorized"][min(max(status.rawValue, 0), 3)])")
        switch status {
        case .authorized: open()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
                LabLog.log("talk mic: access request \(ok ? "granted" : "refused")")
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
            self.tap.prepare()
            self.tally.flush()
            LabLog.log("talk mic closed")
        }
        lock.lock(); closing?.cancel(); closing = item; lock.unlock()
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.lingerSeconds, execute: item)
    }

    private func open() {
        // The permission question can outlast the press: then there is nothing to open for.
        lock.lock(); let wanted = running; lock.unlock()
        guard wanted else { return }
        lock.lock(); heard = false; lock.unlock()
        tap.onSamples = { [weak self] buffer in
            guard let self else { return }
            guard let block = AudioMixer.floats(from: buffer) else { self.tally.add("unreadableBuffers"); return }
            self.lock.lock(); let first = !self.heard; self.heard = true; self.lock.unlock()
            if first { LabLog.log("talk delay: first buffer \(self.sincePress()) ms after the press") }
            self.tally.add("samples", block.samples.count / 2)
            self.onBlock?(TakeVoices.mono(block.samples), block.time)
        }
        tap.start(uid: "") { [weak self] outcome in
            switch outcome {
            case .running(let name): LabLog.log("talk mic capture started: \(name); talk delay: microphone open \(self?.sincePress() ?? 0) ms after the press")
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
