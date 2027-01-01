//
//  ZoomMeetingSDKClient+SharedSound.swift
//  Greenroom
//
//  Puts Zoom's microphone under `ZoomOwnSoundRoute` while "In my video" has the owner's shared sound to send (R69.5), and
//  gives it back afterwards. Replacing Zoom's microphone with ours is only done once our own read of the microphone runs.
//
import Foundation
import ZoomSDK

extension ZoomMeetingSDKClient {

    /// Zoom's "original sound", as it is now. Only read, for the log.
    var originalSoundOn: Bool {
        ZoomSDK.shared().getMeetingService()?.getMeetingActionController().isUseOriginalSoundOn() ?? false
    }

    /// True while Zoom's microphone is ours.
    var sharedSoundMicActive: Bool { sharedSoundMicInstalled }

    /// True from the moment the route is wanted (waiting for the meeting's audio, starting, installed, or given up): a release
    /// or a remake must reach it either way, and a second ask changes nothing.
    var sharedSoundMicBusy: Bool { sharedSoundMicWatch != nil || sharedSoundMicInstalled || ownSound.isStarting }

    /// No voice got through, or the route could not be made: nothing more is tried until it is released.
    var sharedSoundMicGaveUp: Bool { sharedSoundMicWatch?.gaveUp == true }

    enum SharedSoundMicEvent { case on, off, heard, noVoiceReachedZoom, failed }

    /// The shared sound belongs in the microphone: put ours in once the owner is in the meeting's audio, and give Zoom its own
    /// back if no voice gets through (`OwnSoundMicWatch`, R105.6). Ends with `releaseSharedSoundMicrophone`.
    func wantSharedSoundMicrophone(micUID: String, terms: OwnSoundMicWatch.Terms = .init(),
                                   event: @escaping (SharedSoundMicEvent) -> Void) {
        guard !sharedSoundMicBusy else { return }
        sharedSoundMicWanted = (micUID, terms, event)
        watchSharedSoundMicrophone()
    }

    private func watchSharedSoundMicrophone() {
        guard sharedSoundMicWatch == nil, let wanted = sharedSoundMicWanted else { return }
        let micUID = wanted.uid
        sharedSoundMicWatch = OwnSoundMicWatch(terms: wanted.terms)
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepSharedSoundMicrophone(micUID: micUID) }
        }
        sharedSoundMicTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        stepSharedSoundMicrophone(micUID: micUID)
    }

    private func stopSharedSoundWatch() {
        sharedSoundMicTimer?.invalidate(); sharedSoundMicTimer = nil
        sharedSoundMicWatch = nil
    }

    private func stepSharedSoundMicrophone(micUID: String) {
        guard var watch = sharedSoundMicWatch, let event = sharedSoundMicWanted?.event else { return }
        let route: OwnSoundMicWatch.Route = sharedSoundMicInstalled ? .on : ownSound.isStarting ? .starting : .off
        let action = watch.step(now: ProcessInfo.processInfo.systemUptime, inAudio: iAmInAudio, muted: iAmMuted,
                                route: route, sentRecently: ownSound.sentRecently, asked: ownSound.isSending)
        sharedSoundMicWatch = watch
        switch action {
        case .none: break
        case .waitToSettle:
            ZoomShareSender.log("Shared sound in the microphone: in the meeting\u{2019}s audio; waiting \(watch.terms.settle) s for it to settle.")
        case .heard: event(.heard)
        case .install:
            if let n = watch.terms.tryNumber {
                ZoomShareSender.log("Shared sound in the microphone: putting it in, try \(n) of \(RoomSoundTries.limit).")
            }
            routeSharedSoundToMicrophone(micUID: micUID) { [weak self] ok in
                MainActor.assumeIsolated {
                    if !ok { self?.sharedSoundMicWatch?.fail() }
                    event(ok ? .on : .failed)
                }
            }
        case .takeOut:
            ZoomShareSender.log("Shared sound in the microphone: out of the meeting's audio; it goes in again after the next join.")
            takeOutSharedSoundMicrophone()
            event(.off)
        case .giveUp:
            let waited = ownSound.isSending ? OwnSoundMicWatch.silenceLimit : watch.terms.unaskedLimit
            ZoomShareSender.log("Shared sound in the microphone: unmuted, but Zoom took no sound for \(waited) s\(ownSound.isSending ? "" : " and never asked for it").")
            takeOutSharedSoundMicrophone()
            event(.noVoiceReachedZoom)
        }
    }

    /// Start reading the microphone, then make it Zoom's. `completion(false)` leaves Zoom's own microphone untouched. A release
    /// before the tap answers cancels the start and `completion` is not called (R105.3).
    private func routeSharedSoundToMicrophone(micUID: String, completion: @escaping (Bool) -> Void) {
        guard !sharedSoundMicInstalled else { completion(true); return }
        ownSound.onTaken = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.soundMute.taken() } }
        }
        // The call dropped our microphone itself: if your voice is held, it is muted there at once.
        ownSound.onLetGo = { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.sharedSoundMicInstalled, self.ownSound.voiceHeld else { return }
                    self.soundMute.asked()
                    _ = self.setMyMute(true)
                    self.holdMyMicrophone(true)   // not taken any more: the silent one goes in at once
                }
            }
        }
        ownSound.onTapLost = { [weak self] why in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    ZoomShareSender.log("Shared sound in the microphone: lost the microphone (\(why)); Zoom's own microphone comes back.")
                    self?.sharedSoundReadingLost()
                }
            }
        }
        ownSound.onInputMoved = { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.sharedSoundMicInstalled else { return }
                    ZoomShareSender.log("Shared sound in the microphone: the Mac's microphone changed; reading the new one.")
                    // A room: the call keeps ours and only the reading changes.
                    if RoomsSurface.isOn { return self.rereadSharedSoundMicrophone(micUID: micUID) }
                    // The next look puts it in again, reading the new microphone.
                    self.takeOutSharedSoundMicrophone()
                    self.sharedSoundMicWanted?.event(.off)
                }
            }
        }
        ownSound.startTap(uid: micUID) { [weak self] ok in
            MainActor.assumeIsolated {
                guard let self, ok else { completion(false); return }
                guard !self.sharedSoundMicInstalled else { completion(true); return }   // an earlier ask got there first
                guard let controller = ZoomSDK.shared().getRawDataController() else {
                    ZoomShareSender.log("Shared sound in the microphone: the SDK gave no raw data controller.")
                    self.ownSound.stopTap(); completion(false); return
                }
                var helper: ZoomSDKRawDataAudioSourceController?
                let got = controller.getRawDataAudioSourceHelper(&helper)
                guard got == ZoomSDKError_Success, let helper else {
                    ZoomShareSender.log("Shared sound in the microphone: getRawDataAudioSourceHelper returned \(Self.errorName(got)).")
                    self.ownSound.stopTap(); completion(false); return
                }
                self.ownSound.noteGiven()
                let set = helper.setExternalAudioSource(self.ownSound)
                guard set == ZoomSDKError_Success else {
                    ZoomShareSender.log("Shared sound in the microphone: setExternalAudioSource returned \(Self.errorName(set)); Zoom's own microphone stays.")
                    self.ownSound.stopTap(); completion(false); return
                }
                self.sharedSoundMicInstalled = true
                self.soundMute.taken()
                self.silentMicInstalled = false   // ours took its place (and holds your voice back if asked to)
                self.silentMic.forget()
                completion(true)
            }
        }
    }

    /// A room's Mute the call has not confirmed yet: your voice is kept from reaching the call at all. With the shared
    /// sound's microphone really in place it sends your part as silence; otherwise a microphone that sends nothing takes
    /// the SDK's place, and `false` gives the SDK its own back. Returns whether that is so. Safe to ask again.
    @discardableResult
    func holdMyMicrophone(_ hold: Bool) -> Bool {
        if sharedSoundMicInstalled {
            if !hold || soundMute.oursHolds(installed: true, taken: ownSound.isTaken) { return true }
        } else {
            guard hold != silentMicInstalled || (!hold && silentMic.inUse) else { return true }
        }
        var helper: ZoomSDKRawDataAudioSourceController?
        guard let controller = ZoomSDK.shared().getRawDataController(),
              controller.getRawDataAudioSourceHelper(&helper) == ZoomSDKError_Success, let helper else {
            return false
        }
        let result = helper.setExternalAudioSource(hold ? silentMic : nil)
        ZoomShareSender.log("Mute not confirmed: \(hold ? "silent microphone in" : "own microphone back") (\(Self.errorName(result))).")
        guard result == ZoomSDKError_Success else { return false }
        silentMicInstalled = hold
        // The silent one took our place: ours is let go, to be put in again.
        if sharedSoundMicInstalled {
            sharedSoundMicInstalled = false
            soundMute.keep()
            ownSound.stopTap()
            if !sharedSoundMicGaveUp { stopSharedSoundWatch() }
            onSharedSoundLost?()
        }
        return true
    }

    /// The reading of your microphone died. It is never kept: released (the call muted first, if your voice is held) and
    /// tried again by the coordinator.
    private func sharedSoundReadingLost() {
        ownSound.dropReading()
        if RoomsSurface.isOn {
            releaseSharedSoundMicrophone()
            onSharedSoundLost?()
        } else {
            sharedSoundMicWatch?.fail()
            takeOutSharedSoundMicrophone()
            sharedSoundMicWanted?.event(.failed)
        }
    }

    /// The call may have let go of ours without saying (it reconnected): it is given to the SDK again.
    func retakeSharedSoundMicrophoneIfStale() {
        guard sharedSoundMicInstalled, ownSound.isStale, isJoined,
              let controller = ZoomSDK.shared().getRawDataController() else { return }
        var helper: ZoomSDKRawDataAudioSourceController?
        guard controller.getRawDataAudioSourceHelper(&helper) == ZoomSDKError_Success, let helper else { return }
        ownSound.noteGiven()
        let result = helper.setExternalAudioSource(ownSound)
        ZoomShareSender.log("Shared sound in the microphone: given to Zoom again (\(Self.errorName(result))).")
    }

    /// A room's button is what the next join of the call's sound starts with, so a muted room is never heard while it
    /// joins. Nil, as the room closes, puts the setting back as it was.
    func muteMicOnJoin(_ muted: Bool?) {
        guard muted != nil || micOnJoinBefore != nil, muted == nil || muted != micOnJoinSet,
              let audio = ZoomSDK.shared().getSettingService()?.getAudioSetting() else { return }
        guard let muted else {
            if let before = micOnJoinBefore { _ = audio.enableMuteMicJoinVoip(before) }
            micOnJoinBefore = nil
            micOnJoinSet = nil
            return
        }
        if micOnJoinBefore == nil { micOnJoinBefore = audio.isMuteMicWhenJoinMeetingOn() }
        if audio.enableMuteMicJoinVoip(muted) == ZoomSDKError_Success { micOnJoinSet = muted }
    }

    /// The call has a microphone that can carry your voice: the silent one is out, and the SDK has let go of it.
    var myMicrophoneIsBack: Bool { sharedSoundMicInstalled || (!silentMicInstalled && !silentMic.inUse) }

    // MARK: A room's Mute while the shared sound rides in your microphone (R11.12)

    /// Your voice can be silenced here with the call left unmuted, so the shared sound goes on.
    var soundRiding: Bool { soundMute.riding(installed: sharedSoundMicInstalled, taken: ownSound.isTaken) }

    /// Every press and twice a second: your voice is held exactly while the room is muted, and the call's own mute is
    /// lifted only when it is one we put there and our microphone is in its place.
    func followRoomSound(muted: Bool, onAudio: Bool, firstLook: Bool, now: Date) {
        soundRoomClosed = false
        ownSound.voiceHeld = muted
        switch soundMute.look(roomMuted: muted, callMuted: onAudio && iAmMuted, hostMuted: onAudio && iAmMutedByHost,
                              riding: onAudio && soundRiding, sending: ownSound.isSending,
                              firstLook: onAudio && firstLook, now: now) {   // .unmuteCall notes the unmute itself
        case .none: break
        case .unmuteCall:
            ZoomShareSender.log("Mute: the call is unmuted so the shared sound goes on; your voice is silenced here.")
            _ = setMyMute(false)
        case .muteCall:
            ZoomShareSender.log("Mute: the call never asked for our microphone; muted in the call again.")
            _ = setMyMute(true)
        }
    }

    /// The room closed. A held voice stays held until the call is muted or over.
    func roomSoundClosed() {
        guard sharedSoundMicInstalled, ownSound.voiceHeld else { ownSound.voiceHeld = false; return }
        soundRoomClosed = true
        releaseSharedSoundMicrophone()
    }

    /// The share wants our microphone while it waited to be let go.
    func keepSharedSoundMicrophone(micUID: String) {
        // Not one that is leaving because no voice got through it.
        guard soundMute.leaving, !sharedSoundMicGaveUp else { return }
        soundMute.keep()
        soundMuteWait?.cancel()
        soundMuteWait = nil
        watchSharedSoundMicrophone()   // the release had stopped it
        if !ownSound.isReading { rereadSharedSoundMicrophone(micUID: micUID) }
    }

    /// Another microphone: only our reading changes.
    func rereadSharedSoundMicrophone(micUID: String) {
        ownSound.restartReading(uid: micUID) { [weak self] ok in
            MainActor.assumeIsolated { if !ok { self?.sharedSoundReadingLost() } }
        }
    }

    /// Nothing of you can reach the call: it is over, or this Mac is in the meeting with no computer sound.
    private var soundCallOver: Bool {
        guard let service = ZoomSDK.shared().getMeetingService() else { return true }
        let status = service.getMeetingStatus()
        return status == ZoomSDKMeetingStatus_Idle || status == ZoomSDKMeetingStatus_Ended
            || status == ZoomSDKMeetingStatus_Failed || status == ZoomSDKMeetingStatus_Disconnecting
            || (status == ZoomSDKMeetingStatus_InMeeting && !iHaveJoinedAudio)
    }

    /// The shared sound no longer belongs in the microphone: stop watching and give Zoom its own back.
    func releaseSharedSoundMicrophone() {
        stopSharedSoundWatch()
        takeOutSharedSoundMicrophone()
    }

    /// Give Zoom its own microphone back and stop reading ours. In a room that is muted, the call's own mute comes
    /// first: until the call is believed muted ours stays in, sending no voice. A call that never says so gets the
    /// silent microphone in our place, so the wait ends.
    private func takeOutSharedSoundMicrophone() {
        var source: ZoomSilentMicrophone?
        if sharedSoundMicInstalled, RoomsSurface.isOn {
            let step = soundMute.release(voiceHeld: ownSound.voiceHeld, callOver: soundCallOver, callMuted: iAmMuted,
                                         hostMuted: iAmMutedByHost, now: Date())
            if step != .now {
                _ = setMyMute(true)
                if step == .swapForSilence { source = silentMic } else { return waitToLetGo() }
            }
        }
        var helper: ZoomSDKRawDataAudioSourceController?
        let controller = sharedSoundMicInstalled ? ZoomSDK.shared().getRawDataController() : nil
        if controller?.getRawDataAudioSourceHelper(&helper) != ZoomSDKError_Success { helper = nil }
        if let source {
            // Ours is let go only once the silent one is really in.
            guard let helper, helper.setExternalAudioSource(source) == ZoomSDKError_Success else { return waitToLetGo() }
            silentMicInstalled = true
            soundMute.keep()
        }
        soundMuteWait?.cancel()
        soundMuteWait = nil
        ownSound.stopTap()
        if soundRoomClosed { soundRoomClosed = false; ownSound.voiceHeld = false }
        guard sharedSoundMicInstalled else { return }
        sharedSoundMicInstalled = false
        guard source == nil else {
            ZoomShareSender.log("Shared sound in the microphone: the call never said it was muted; a silent microphone is in.")
            if !sharedSoundMicGaveUp { stopSharedSoundWatch() }
            onSharedSoundLost?()
            return
        }
        giveZoomItsMicrophone(attempt: 1)
    }

    /// Ours has stopped, so while Zoom still points at it nobody hears the owner: a refusal is asked again.
    private func giveZoomItsMicrophone(attempt: Int) {
        // Ours went in again meanwhile, or a room's silent one is meant to be there.
        guard !sharedSoundMicInstalled, !silentMicInstalled else { return }
        var helper: ZoomSDKRawDataAudioSourceController?
        var result = ZoomSDKError_Failed
        if let controller = ZoomSDK.shared().getRawDataController(),
           controller.getRawDataAudioSourceHelper(&helper) == ZoomSDKError_Success, let helper {
            result = helper.setExternalAudioSource(nil)
        }
        ZoomShareSender.log("Shared sound in the microphone: gave Zoom its own microphone back (\(Self.errorName(result))).")
        guard result != ZoomSDKError_Success, isJoined, attempt < 5 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated { self?.giveZoomItsMicrophone(attempt: attempt + 1) }
        }
    }

    private func waitToLetGo() {
        guard soundMuteWait == nil else { return }
        soundMuteWait = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled else { return }
            self.soundMuteWait = nil
            if self.soundMute.leaving { self.takeOutSharedSoundMicrophone() }
        }
    }
}

/// A microphone that sends nothing. It says whether the SDK still has hold of it: the SDK calls in on its own threads.
final class ZoomSilentMicrophone: NSObject, ZoomSDKVirtualAudioMicDelegate {
    private let lock = NSLock()
    private var held = false
    var inUse: Bool { lock.lock(); defer { lock.unlock() }; return held }
    func forget() { set(false) }
    private func set(_ on: Bool) { lock.lock(); held = on; lock.unlock() }

    func onMicInitialize(_ rawdataSender: ZoomSDKAudioRawDataSender?) { set(true) }
    func onMicStartSend() { set(true) }
    func onMicStopSend() {}
    func onMicUninitialized() { set(false) }
}
