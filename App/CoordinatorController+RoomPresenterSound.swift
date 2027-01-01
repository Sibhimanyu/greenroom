//
//  CoordinatorController+RoomPresenterSound.swift
//  Greenroom Rooms
//
//  The Mac behind `PresenterSoundCore`: its outlets (the call\u{2019}s share, your speakers, the recording) and a look at
//  the room four times a second, only while a laptop sends sound.
//
import AVFoundation
import Foundation

/// The presenter\u{2019}s sound on this Mac\u{2019}s speakers, when no guests\u{2019} sound is playing there already. The engine is made at
/// the first block and let go with `stop`. Blocks come on one queue.
final class PresenterSoundEars: @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var queued = 0
    /// When the last block came, while an engine is up.
    private var fedAt: Double?
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!

    func play(_ stereo: [Float]) {
        lock.lock(); defer { lock.unlock() }
        fedAt = ProcessInfo.processInfo.systemUptime
        if engine?.isRunning != true {
            let made = AVAudioEngine(), node = AVAudioPlayerNode()
            RoomSpeaker.route(made.outputNode.audioUnit)
            made.attach(node)
            made.connect(node, to: made.mainMixerNode, format: format)
            guard (try? made.start()) != nil else { return }
            node.play()
            engine = made; player = node; queued = 0
        }
        // Nothing waiting (the start, or run dry): 30 ms of quiet first, or every late block would be a hole.
        if queued == 0, let quiet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_440) {
            quiet.frameLength = quiet.frameCapacity
            for c in 0..<2 { quiet.floatChannelData?[c].update(repeating: 0, count: 1_440) }
            schedule(quiet)
        }
        // Never more than 200 ms waiting: late sound is dropped, not queued.
        guard queued < 20,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(stereo.count / 2)),
              let channels = buffer.floatChannelData else { return }
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { channels[0][i] = stereo[2 * i]; channels[1][i] = stereo[2 * i + 1] }
        schedule(buffer)
    }

    /// Under the lock.
    private func schedule(_ buffer: AVAudioPCMBuffer) {
        queued += 1
        player?.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            // Off the render thread; the count only.
            DispatchQueue.global(qos: .userInitiated).async { self.lock.withLock { self.queued = max(0, self.queued - 1) } }
        }
    }

    /// Another speaker: the running one is let go, and the next block makes one there.
    @MainActor static func restart() { PresenterSoundState.ears.stop() }

    /// Nothing has fed it for a while: let go.
    func stopIfIdle() {
        let idle = lock.withLock { PresenterSoundRules.earsIdle(lastBlock: fedAt, now: ProcessInfo.processInfo.systemUptime) }
        if idle { stop() }
    }

    func stop() {
        lock.lock()
        let old = engine, node = player
        engine = nil; player = nil; queued = 0; fedAt = nil
        lock.unlock()
        node?.stop()
        old?.stop()
    }
}

@MainActor
private enum PresenterSoundState {
    static var timer: Timer?
    static let ears = PresenterSoundEars()
    /// The take the sound is written to, read on the sound\u{2019}s queue.
    final class Take: @unchecked Sendable {
        private let lock = NSLock()
        private weak var kept: SessionRecorder?
        var recorder: SessionRecorder? {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }
    }
    static let take = Take()
}

extension CoordinatorController {

    /// A laptop said something about its sound. The looking starts with the first sound and stops after the last.
    func followPresenterSound() {
        let core = PresenterSoundCore.shared
        guard roomIsOpen, core.sending else { return stopFollowingPresenterSound() }
        if PresenterSoundState.timer == nil {
            let take = PresenterSoundState.take, ears = PresenterSoundState.ears
            let share = zoomChatClient.shareAudio, microphone = zoomChatClient.ownSound
            var outlets = PresenterSoundCore.Outlets()
            // In the call by its share\u{2019}s own sound; where your sound rides in your microphone instead, by that.
            outlets.call = { samples in
                if share.isSending { share.send(samples) } else if microphone.isSending { microphone.pushToMicrophone(samples) }
            }
            outlets.ears = { ears.play($0) }
            outlets.record = { slot, name, track, mix, time in
                take.recorder?.appendPresenterSound(slot: slot, name: PresenterSoundRules.trackName(name), track: track, mix: mix, at: time)
            }
            outlets.changed = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.objectWillChange.send() } }
            }
            core.use(outlets)
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.lookAtPresenterSound() }
            }
            RunLoop.main.add(timer, forMode: .common)
            PresenterSoundState.timer = timer
        }
        lookAtPresenterSound()
    }

    private func lookAtPresenterSound() {
        let core = PresenterSoundCore.shared
        guard roomIsOpen, core.sending else { return stopFollowingPresenterSound() }
        let rtc = PresenterRTC.shared
        let shared = shareTarget.kind == .presentation ? rtc.onAirSlot : nil
        let zoom = roomIsCall && zoomChatClient.isJoined
        let guests = oneLinkGuestCount > 0
        PresenterSoundState.take.recorder = recorder
        if guests { PresenterSoundState.ears.stop() } else { PresenterSoundState.ears.stopIfIdle() }
        core.look(.init(shared: shared, name: rtc.presenters.first { $0.slot == shared }?.name ?? "", zoomCall: zoom, guests: guests))
        if zoom && zoomChatClient.meetingRoster().contains(where: \.isTalking) {
            core.talking(at: CMClockGetTime(CMClockGetHostTimeClock()).seconds)
        }
    }

    private func stopFollowingPresenterSound() {
        if !roomIsOpen { PresenterSoundCore.shared.reset() }
        guard PresenterSoundState.timer != nil else { return }
        PresenterSoundState.timer?.invalidate()
        PresenterSoundState.timer = nil
        PresenterSoundState.take.recorder = nil
        PresenterSoundState.ears.stop()
    }
}
