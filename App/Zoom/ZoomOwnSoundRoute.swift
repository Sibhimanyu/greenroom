//
//  ZoomOwnSoundRoute.swift
//  Greenroom
//
//  Where the owner's shared computer sound goes in the meeting (docs/specs/studio-recording.md R69.5, meeting-audio R11.3).
//  As a share: Zoom's share audio source (`ZoomShareAudioSource`). In my video there is no share, so the sound is mixed into
//  the microphone sent to Zoom, once: this object is Zoom's external microphone (`ZoomSDKVirtualAudioMicDelegate`), reads
//  the real microphone itself (`MicrophoneTap`, 48 kHz stereo Float), adds the shared sound (`ShareDeliveryRules.mix`) and
//  sends the sum. Installing an external microphone replaces Zoom's own, so it is installed only after the tap runs and is
//  removed again if the tap is lost (the owner is never left silent). `ShareDeliveryRules.soundDestination` says which
//  way is on; `destination` is read from the audio queue, so it sits behind a lock.
//  Zoom types stay in App/Zoom.
//
import AVFoundation
import Foundation
import ZoomSDK

final class ZoomOwnSoundRoute: NSObject, ZoomSDKVirtualAudioMicDelegate {
    private let shareAudio: ZoomShareAudioSource
    private let lock = NSLock()
    private var destination = ShareDeliveryRules.SoundDestination.none
    private var ring = ShareSoundRing()
    private var sender: ZoomSDKAudioRawDataSender?
    private var sending = false
    private var tap: MicrophoneTap?
    private var failures = 0

    init(shareAudio: ZoomShareAudioSource) { self.shareAudio = shareAudio }

    private static func note(_ message: String) { ZoomShareSender.log("Shared sound in the microphone: \(message)") }

    // MARK: The shared sound (from the capture's queue)

    func setDestination(_ value: ShareDeliveryRules.SoundDestination) {
        lock.lock(); destination = value; if value != .microphone { ring.clear() }; lock.unlock()
    }

    /// One block of the owner's shared sound, interleaved stereo Float at 48 kHz.
    func offer(_ samples: [Float]) {
        lock.lock(); let dest = destination; if dest == .microphone { ring.push(samples) }; lock.unlock()
        if dest == .shareChannel, OwnSharedSoundRules.sendsToZoom(channelRunning: shareAudio.isSending) { shareAudio.send(samples) }
    }

    // MARK: The microphone (on the tap's queue)

    private func micBlock(_ buffer: CMSampleBuffer) {
        guard let mic = AudioMixer.floats(from: buffer) else { return }
        lock.lock()
        let share = ring.pop(mic.samples.count)
        let current = sender, live = sending
        lock.unlock()
        guard live, let current else { return }
        var data = OwnSharedSoundRules.int16Bytes(ShareDeliveryRules.mix(mic: mic.samples, share: share))
        guard !data.isEmpty else { return }
        let length = UInt32(data.count)
        let result = data.withUnsafeMutableBytes { raw -> ZoomSDKError in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else { return ZoomSDKError_InvalidParameter }
            return current.send(base, dataLength: length, sampleRate: 48_000, channel: ZoomSDKAudioChannel_Stereo)
        }
        guard result != ZoomSDKError_Success else { return }
        lock.lock(); failures += 1; let first = failures == 1; lock.unlock()
        if first { Self.note("Zoom refused a block of the microphone (\(ZoomMeetingSDKClient.errorName(result)))") }
    }

    // MARK: Start and stop (main)

    /// Reads the microphone (`uid`, "" is the system's); `completion(true)` once it runs and Zoom's microphone may be replaced.
    func startTap(uid: String, completion: @escaping (Bool) -> Void) {
        guard tap == nil else { completion(true); return }
        let made = MicrophoneTap()
        made.onSamples = { [weak self] buffer in self?.micBlock(buffer) }
        made.onEvent = { [weak self] event in
            if case .deviceLost(let why) = event { self?.onTapLost?(why) }
        }
        tap = made
        made.start(uid: uid) { [weak self] outcome in
            guard case .running(let name) = outcome else {
                Self.note("the microphone could not be read (\(outcome)); the shared sound stays out of the meeting.")
                self?.tap = nil
                DispatchQueue.main.async { completion(false) }
                return
            }
            Self.note("reading \(name).")
            DispatchQueue.main.async { completion(true) }
        }
    }

    /// The microphone was lost while the route was on: the client removes the external microphone so Zoom's own comes back.
    var onTapLost: ((String) -> Void)?

    func stopTap() {
        tap?.stop(); tap = nil
        lock.lock(); ring.clear(); sending = false; sender = nil; lock.unlock()
    }

    // MARK: ZoomSDKVirtualAudioMicDelegate

    func onMicInitialize(_ rawdataSender: ZoomSDKAudioRawDataSender?) {
        lock.lock(); sender = rawdataSender; failures = 0; lock.unlock()
        Self.note("Zoom set up our microphone (sender \(rawdataSender == nil ? "MISSING" : "present")).")
    }
    func onMicStartSend() { lock.lock(); sending = true; lock.unlock(); Self.note("Zoom asked for the microphone.") }
    func onMicStopSend() { lock.lock(); sending = false; lock.unlock(); Self.note("Zoom stopped asking for the microphone (muted or the meeting ended).") }
    func onMicUninitialized() { lock.lock(); sender = nil; sending = false; lock.unlock() }
}
