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

    /// True while Zoom's microphone is ours.
    var sharedSoundMicActive: Bool { sharedSoundMicInstalled }

    /// True from the moment the route is wanted (waiting for the meeting's audio, starting, installed, or given up): a release
    /// or a remake must reach it either way, and a second ask changes nothing.
    var sharedSoundMicBusy: Bool { sharedSoundMicWatch != nil || sharedSoundMicInstalled || ownSound.isStarting }

    enum SharedSoundMicEvent { case on, off, noVoiceReachedZoom, failed }

    /// The shared sound belongs in the microphone: put ours in once the owner is in the meeting's audio, and give Zoom its own
    /// back if no voice gets through (`OwnSoundMicWatch`, R105.6). Ends with `releaseSharedSoundMicrophone`.
    func wantSharedSoundMicrophone(micUID: String, event: @escaping (SharedSoundMicEvent) -> Void) {
        guard !sharedSoundMicBusy else { return }
        sharedSoundMicWatch = OwnSoundMicWatch()
        ownSound.onTapLost = { [weak self] why in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.sharedSoundMicInstalled else { return }
                    ZoomShareSender.log("Shared sound in the microphone: lost the microphone (\(why)); Zoom's own microphone is back.")
                    self.sharedSoundMicWatch?.fail()
                    self.takeOutSharedSoundMicrophone()
                    event(.failed)
                }
            }
        }
        ownSound.onInputMoved = { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.sharedSoundMicInstalled else { return }
                    // The next look puts it in again, reading the new microphone.
                    ZoomShareSender.log("Shared sound in the microphone: the Mac's microphone changed; reading the new one.")
                    self.takeOutSharedSoundMicrophone()
                    event(.off)
                }
            }
        }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepSharedSoundMicrophone(micUID: micUID, event: event) }
        }
        sharedSoundMicTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        stepSharedSoundMicrophone(micUID: micUID, event: event)
    }

    private func stepSharedSoundMicrophone(micUID: String, event: @escaping (SharedSoundMicEvent) -> Void) {
        guard var watch = sharedSoundMicWatch else { return }
        let route: OwnSoundMicWatch.Route = sharedSoundMicInstalled ? .on : ownSound.isStarting ? .starting : .off
        let action = watch.step(now: ProcessInfo.processInfo.systemUptime, inAudio: iAmInAudio, muted: iAmMuted,
                                route: route, sentRecently: ownSound.sentRecently)
        sharedSoundMicWatch = watch
        switch action {
        case .none: break
        case .install:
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
            ZoomShareSender.log("Shared sound in the microphone: unmuted, but Zoom took no sound for \(Int(OwnSoundMicWatch.silenceLimit)) s.")
            takeOutSharedSoundMicrophone()
            event(.noVoiceReachedZoom)
        }
    }

    /// Start reading the microphone, then make it Zoom's. `completion(false)` leaves Zoom's own microphone untouched. A release
    /// before the tap answers cancels the start and `completion` is not called (R105.3).
    private func routeSharedSoundToMicrophone(micUID: String, completion: @escaping (Bool) -> Void) {
        guard !sharedSoundMicInstalled else { completion(true); return }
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
                let set = helper.setExternalAudioSource(self.ownSound)
                guard set == ZoomSDKError_Success else {
                    ZoomShareSender.log("Shared sound in the microphone: setExternalAudioSource returned \(Self.errorName(set)); Zoom's own microphone stays.")
                    self.ownSound.stopTap(); completion(false); return
                }
                self.sharedSoundMicInstalled = true
                completion(true)
            }
        }
    }

    /// The shared sound no longer belongs in the microphone: stop watching and give Zoom its own back.
    func releaseSharedSoundMicrophone() {
        sharedSoundMicTimer?.invalidate(); sharedSoundMicTimer = nil
        sharedSoundMicWatch = nil
        takeOutSharedSoundMicrophone()
    }

    /// Give Zoom its own microphone back and stop reading ours.
    private func takeOutSharedSoundMicrophone() {
        ownSound.stopTap()
        guard sharedSoundMicInstalled else { return }
        sharedSoundMicInstalled = false
        giveZoomItsMicrophone(attempt: 1)
    }

    /// Ours has stopped, so while Zoom still points at it nobody hears the owner: a refusal is asked again.
    private func giveZoomItsMicrophone(attempt: Int) {
        guard !sharedSoundMicInstalled else { return }   // ours went in again meanwhile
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
}
