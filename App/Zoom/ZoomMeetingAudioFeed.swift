//
//  ZoomMeetingAudioFeed.swift
//  Greenroom
//
//  Everyone else's voices for the recording (docs/specs/meeting-audio.md).
//  Zoom hands out raw audio only while a raw recording runs, and only to a
//  host with "Record to computer files" on. So `start()` asks, in this order:
//  can we record, start the raw recording, get the audio helper, subscribe.
//  What comes back is Zoom's MIXED stream: everyone except us, plus Zoom's
//  "this meeting is being recorded" prompt. Our own voice is the microphone's
//  job; the one-way streams are never used (they would double voices).
//
//  The one-way streams (one per person, docs/specs/recording-voices-and-chat.md)
//  are handed on separately and only when `onVoiceSamples` is set: the same
//  conversion, one stamp clock per user id, the local user left out (the
//  recorder uses Greenroom's own microphone for that voice).
//
//  Zoom types stay in this file. The recorder gets plain stereo Float32 at
//  48 kHz and a host-clock stamp. Calls into the SDK are main-thread; the
//  audio callbacks arrive on SDK threads and only copy and hand on.
//
//  Pause is the recorder's business: the raw recording keeps running, because
//  stopping and starting it would announce the recording to the meeting again.
//

import Foundation
import CoreMedia
import ZoomSDK

final class ZoomMeetingAudioFeed: NSObject, ZoomSDKAudioRawDataDelegate {
    /// The SDK-thread work, thread-safe and Zoom-free (`MeetingAudioIntake`, R105.1). The handlers below live there, behind its lock.
    private let intake = MeetingAudioIntake()

    /// Stereo Float32 at 48 kHz and the host-clock seconds of its first frame.
    /// Called on an SDK thread; never block in it.
    var onSamples: (([Float], Double) -> Void)? {
        get { intake.onSamples }
        set { intake.onSamples = newValue }
    }
    /// One person's voice (never the local user's): their Zoom user id, stereo Float32 at
    /// 48 kHz and the host-clock seconds of its first frame. SDK thread; never block in it.
    /// Set only when separate voices are wanted; nil costs nothing.
    var onVoiceSamples: ((UInt32, [Float], Double) -> Void)? {
        get { intake.onVoiceSamples }
        set { intake.onVoiceSamples = newValue }
    }
    /// Computer sound someone else shares with their screen (meeting-audio R10): their Zoom user id,
    /// stereo Float32 at 48 kHz and the host-clock seconds of its first frame. Never the local
    /// user's own share. SDK thread; never block in it. Nil drops it.
    var onShareSamples: ((UInt32, [Float], Double) -> Void)? {
        get { intake.onShareSamples }
        set { intake.onShareSamples = newValue }
    }
    /// Zoom's audio could not be used after the feed started (called once per start). SDK thread.
    var onUnusable: ((MeetingAudioRefusal) -> Void)? {
        get { intake.onUnusable }
        set { intake.onUnusable = newValue }
    }

    // Main-thread state.
    private var helper: ZoomSDKAudioRawDataHelper?
    /// The one owner of Zoom's raw recording, shared with the people video feed (R28.1).
    private let raw: ZoomRawRecording
    private var holdsRaw = false

    init(rawRecording: ZoomRawRecording) { raw = rawRecording }

    var isRunning: Bool { intake.isRunning }

    /// Main thread. Nil when the audio is flowing; otherwise why it is not
    /// (and nothing is left running).
    @discardableResult
    func start(isHost: Bool?) -> MeetingAudioRefusal? {
        if isRunning { return nil }
        if let refused = raw.acquire(.audio) {
            if refused.stage == "record controller" { return .wouldNotStart }
            Self.note("\(refused.stage): no (\(ZoomMeetingSDKClient.errorName(refused.error)) = \(refused.error.rawValue)).")
            return refused.stage == "canStartRawRecording" ? .whenZoomRefuses(isHost: isHost) : .wouldNotStart
        }
        holdsRaw = true
        var found: ZoomSDKAudioRawDataHelper?
        let got = ZoomSDK.shared().getRawDataController()?.getAudioRawDataHelper(&found) ?? ZoomSDKError_Uninit
        guard got == ZoomSDKError_Success, let found else {
            Self.note("no audio helper (\(ZoomMeetingSDKClient.errorName(got)) = \(got.rawValue)).")
            stopRawRecording()
            return .wouldNotStart
        }
        let me = ZoomSDK.shared().getMeetingService()?.getMeetingActionController().getMyself()?.getUserID()
        intake.begin(localUserID: me)
        found.delegate = self
        let subscribed = found.subscribe()
        guard subscribed == ZoomSDKError_Success else {
            Self.note("subscribing to the audio was refused (\(ZoomMeetingSDKClient.errorName(subscribed)) = \(subscribed.rawValue)).")
            intake.end()
            found.delegate = nil
            stopRawRecording()
            return .wouldNotStart
        }
        helper = found
        Self.note("on: the meeting\u{2019}s audio is being recorded.")
        return nil
    }

    /// Main thread. Safe to call again and when nothing runs.
    func stop() {
        intake.end()   // from here every late callback is dropped
        if let helper {
            let r = helper.unSubscribe()
            helper.delegate = nil
            Self.note("off: unsubscribed (\(ZoomMeetingSDKClient.errorName(r))).")
            self.helper = nil
        }
        stopRawRecording()
    }

    /// Lets go of the raw recording; it stops only when the people feed does not need it either.
    private func stopRawRecording() {
        guard holdsRaw else { return }
        holdsRaw = false
        raw.release(.audio)
    }

    private static func note(_ message: String) {
        ZoomMeetingSDKClient.logLicenceLine("Meeting audio: \(message)")
    }

    // MARK: ZoomSDKAudioRawDataDelegate (SDK threads)
    // Each callback copies Zoom's buffer inside the call (the pointer is Zoom's afterwards) and hands it to the intake.

    private static func hostSeconds() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    /// A block's bytes for the length Zoom states: never negative, so the buffer view cannot trap.
    private static func bytes(of data: ZoomSDKAudioRawData, _ buffer: UnsafeMutablePointer<CChar>) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: buffer, count: max(0, Int(data.getBufferLen())))
    }

    func onMixedAudioRawDataReceived(_ data: ZoomSDKAudioRawData?) {
        guard let data, let buffer = data.getBuffer() else { return }
        intake.mixed(bytes: Self.bytes(of: data, buffer), sampleRate: data.getSampleRate(),
                     channels: data.getChannelNum(), arrival: Self.hostSeconds())
    }

    func onOneWayAudioRawDataReceived(_ data: ZoomSDKAudioRawData?, userID: UInt32) {
        guard let data, let buffer = data.getBuffer() else { return }
        intake.oneWay(userID: userID, bytes: Self.bytes(of: data, buffer), sampleRate: data.getSampleRate(),
                      channels: data.getChannelNum(), arrival: Self.hostSeconds())
    }
    func onOneWayAudioRawDataReceived(_ data: ZoomSDKAudioRawData?, nodeID: UInt32) {}
    /// The old form has no sharer: nothing to name, nothing to skip the owner by (R10.1).
    func onShareAudioRawDataReceived(_ data: ZoomSDKAudioRawData?) {}

    /// Computer sound shared with a screen (R10). Zoom sends it apart from the mixed stream.
    func onShareAudioRawDataReceived(_ data: ZoomSDKAudioRawData?, userID: UInt32) {
        guard let data, let buffer = data.getBuffer() else { return }
        let first = intake.shared(userID: userID, bytes: Self.bytes(of: data, buffer), sampleRate: data.getSampleRate(),
                                  channels: data.getChannelNum(), arrival: Self.hostSeconds())
        if first {
            Self.note("Shared sound: first block from Zoom user \(userID). Share audio arrives on its own callback.")
        }
    }
    func onOneWayInterpreterAudioRawDataReceived(_ data: ZoomSDKAudioRawData, strLanguageName languageName: String) {}
}
