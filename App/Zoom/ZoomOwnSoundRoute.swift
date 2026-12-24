//
//  ZoomOwnSoundRoute.swift
//  Greenroom
//
//  Where the owner's shared computer sound goes in the meeting (docs/specs/studio-recording.md R69.5, meeting-audio R11.3).
//  As a share: Zoom's share audio source (`ZoomShareAudioSource`). In my video there is no share, so the sound is mixed into
//  the microphone sent to Zoom, once: this object is Zoom's external microphone (`ZoomSDKVirtualAudioMicDelegate`), reads
//  the real microphone itself (`MicrophoneTap`, 48 kHz stereo Float), adds the shared sound (`ShareDeliveryRules.mix`) and
//  sends the sum. Installing an external microphone replaces Zoom's own, so it is installed only after the tap runs, only
//  once the owner is in the meeting's audio, and removed again if the tap is lost or Zoom takes nothing (`OwnSoundMicWatch`,
//  R105.6: the owner is never left silent). `SoundRoutes` says which
//  way is on; the sound router (`SoundRouter`) decides and delivers through `ZoomSoundSink`.
//  Zoom types stay in App/Zoom.
//
import AVFoundation
import Foundation
import ZoomSDK

final class ZoomOwnSoundRoute: NSObject, ZoomSDKVirtualAudioMicDelegate {
    private let shareAudio: ZoomShareAudioSource
    /// The ring, the tap's lifecycle and the "Zoom asked" flag: one lock, Zoom-free, tested (R105.3).
    private let core = OwnSoundMicCore()
    /// Everything else here (the sender, the tap, the lost handler, the failure count) is read and written from main, the tap's
    /// queues and Zoom's threads: only under this lock.
    private let lock = NSLock()
    private var sender: ZoomSDKAudioRawDataSender?
    private var tap: MicrophoneTap?
    private var failures = 0
    private var lastSent: TimeInterval = -.infinity
    private var lostHandler: ((String) -> Void)?
    private var inputMovedHandler: (() -> Void)?

    init(shareAudio: ZoomShareAudioSource) { self.shareAudio = shareAudio }

    private static func note(_ message: String) { ZoomShareSender.log("Shared sound in the microphone: \(message)") }

    // MARK: The shared sound (from the capture's queue)

    /// One block of the owner's shared sound for the microphone, interleaved stereo Float at 48 kHz. The sound router
    /// sends it only while the microphone is where the sound goes (`SoundRoutes`).
    func pushToMicrophone(_ samples: [Float]) { core.push(samples) }

    /// The microphone is no longer where the sound goes: what waited in the ring is stale.
    func clearMicrophoneRing() { core.clearRing() }

    /// True from the moment a start is asked for until the tap answers (then `sharedSoundMicActive` takes over).
    var isStarting: Bool { core.phase == .starting }

    /// Zoom took a block of our microphone within the last second (R105.6).
    var sentRecently: Bool {
        lock.lock(); defer { lock.unlock() }
        return ProcessInfo.processInfo.systemUptime - lastSent < 1
    }

    // MARK: The microphone (on the tap's queue)

    private func micBlock(_ buffer: CMSampleBuffer, generation: Int) {
        guard core.isCurrent(generation), let mic = AudioMixer.floats(from: buffer) else { return }
        guard var data = core.block(mic: mic.samples, generation: generation) else { return }
        lock.lock(); let current = sender; lock.unlock()
        guard let current else { return }
        let length = UInt32(clamping: data.count)
        let result = data.withUnsafeMutableBytes { raw -> ZoomSDKError in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return ZoomSDKError_InvalidParameter }
            return current.send(base, dataLength: length, sampleRate: 48_000, channel: ZoomSDKAudioChannel_Stereo)
        }
        guard result != ZoomSDKError_Success else {
            lock.lock(); lastSent = ProcessInfo.processInfo.systemUptime; lock.unlock()
            return
        }
        lock.lock(); failures += 1; let first = failures == 1; lock.unlock()
        if first { Self.note("Zoom refused a block of the microphone (\(ZoomMeetingSDKClient.errorName(result)))") }
    }

    // MARK: Start and stop (main)

    /// Reads the microphone (`uid`, "" is the system's); `completion(true)` once it runs and Zoom's microphone may be replaced.
    /// A second ask while the first is starting joins it. A stop before the answer drops the ask: nobody is called back.
    func startTap(uid: String, completion: @escaping (Bool) -> Void) {
        switch core.start(completion: completion) {
        case .answered: completion(true)
        case .joined: break
        case .begin(let generation):
            let made = MicrophoneTap()
            // A tap that was stopped or replaced may still deliver a block or an event for a moment: it is ignored.
            made.onSamples = { [weak self] buffer in self?.micBlock(buffer, generation: generation) }
            made.onEvent = { [weak self] event in
                guard let self, self.core.isCurrent(generation) else { return }
                self.lock.lock(); let lost = self.lostHandler, moved = self.inputMovedHandler; self.lock.unlock()
                switch event {
                case .deviceLost(let why): lost?(why)
                case .defaultInputChanged: if uid.isEmpty { moved?() }   // a picked microphone stays the picked one
                }
            }
            lock.lock(); tap = made; lock.unlock()
            made.start(uid: uid) { [weak self] outcome in
                guard let self else { return }
                var running = false
                if case .running(let name) = outcome { running = true; Self.note("reading \(name).") }
                let answer = self.core.finish(generation: generation, ok: running)
                guard answer.live else { made.stop(); return }   // stopped meanwhile: the tap is let go with it
                if !running {
                    Self.note("the microphone could not be read (\(outcome)); the shared sound stays out of the meeting.")
                    self.lock.lock(); if self.tap === made { self.tap = nil }; self.lock.unlock()
                    made.stop()
                }
                DispatchQueue.main.async { answer.waiters.forEach { $0(running) } }
            }
        }
    }

    /// The microphone was lost while the route was on: the client removes the external microphone so Zoom's own comes back.
    var onTapLost: ((String) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return lostHandler }
        set { lock.lock(); lostHandler = newValue; lock.unlock() }
    }

    /// The Mac's input moved to another device while we read "the system's": the route must read the new one (R105.6).
    var onInputMoved: (() -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return inputMovedHandler }
        set { lock.lock(); inputMovedHandler = newValue; lock.unlock() }
    }

    func stopTap() {
        core.stop()   // anything in flight is stale from here
        lock.lock(); let old = tap; tap = nil; sender = nil; lastSent = -.infinity; lock.unlock()
        old?.stop()
    }

    // MARK: ZoomSDKVirtualAudioMicDelegate

    func onMicInitialize(_ rawdataSender: ZoomSDKAudioRawDataSender?) {
        lock.lock(); sender = rawdataSender; failures = 0; lock.unlock()
        Self.note("Zoom set up our microphone (sender \(rawdataSender == nil ? "MISSING" : "present")).")
    }
    func onMicStartSend() { core.setSending(true); Self.note("Zoom asked for the microphone.") }
    func onMicStopSend() { core.setSending(false); Self.note("Zoom stopped asking for the microphone (muted or the meeting ended).") }
    func onMicUninitialized() { lock.lock(); sender = nil; lock.unlock(); core.setSending(false) }
}
