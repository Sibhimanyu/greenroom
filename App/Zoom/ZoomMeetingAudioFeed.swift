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
    /// Stereo Float32 at 48 kHz and the host-clock seconds of its first frame.
    /// Called on an SDK thread; never block in it.
    var onSamples: (([Float], Double) -> Void)?
    /// One person's voice (never the local user's): their Zoom user id, stereo Float32 at
    /// 48 kHz and the host-clock seconds of its first frame. SDK thread; never block in it.
    /// Set only when separate voices are wanted; nil costs nothing.
    var onVoiceSamples: ((UInt32, [Float], Double) -> Void)?
    /// Computer sound someone else shares with their screen (meeting-audio R10): their Zoom user id,
    /// stereo Float32 at 48 kHz and the host-clock seconds of its first frame. Never the local
    /// user's own share. SDK thread; never block in it. Nil drops it.
    var onShareSamples: ((UInt32, [Float], Double) -> Void)?
    /// Zoom's audio could not be used after the feed started (called once per start). SDK thread.
    var onUnusable: ((MeetingAudioRefusal) -> Void)?

    // Main-thread state.
    private var helper: ZoomSDKAudioRawDataHelper?
    /// The one owner of Zoom's raw recording, shared with the people video feed (R28.1).
    private let raw: ZoomRawRecording
    private var holdsRaw = false

    init(rawRecording: ZoomRawRecording) { raw = rawRecording }

    // SDK-thread state.
    private let lock = NSLock()
    private var running = false
    private var clock = MeetingAudioClock()
    private var reportedUnusable = false
    private var voiceClocks: [UInt32: MeetingAudioClock] = [:]
    private var localUserID: UInt32?
    private var shareClocks = SharedSoundClocks()

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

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
        lock.lock(); clock.reset(); reportedUnusable = false; voiceClocks = [:]; shareClocks.reset(); localUserID = me; running = true; lock.unlock()
        found.delegate = self
        let subscribed = found.subscribe()
        guard subscribed == ZoomSDKError_Success else {
            Self.note("subscribing to the audio was refused (\(ZoomMeetingSDKClient.errorName(subscribed)) = \(subscribed.rawValue)).")
            lock.lock(); running = false; lock.unlock()
            stopRawRecording()
            return .wouldNotStart
        }
        helper = found
        Self.note("on: the meeting\u{2019}s audio is being recorded.")
        return nil
    }

    /// Main thread. Safe to call again and when nothing runs.
    func stop() {
        lock.lock(); running = false; lock.unlock()
        if let helper {
            let r = helper.unSubscribe()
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

    func onMixedAudioRawDataReceived(_ data: ZoomSDKAudioRawData?) {
        guard let data, let buffer = data.getBuffer() else { return }
        let length = Int(data.getBufferLen())
        let converted = MeetingAudioPCM.floats(bytes: UnsafeRawBufferPointer(start: buffer, count: length),
                                               sampleRate: data.getSampleRate(),
                                               channels: data.getChannelNum())
        let arrival = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        lock.lock()
        guard running else { lock.unlock(); return }
        switch converted {
        case .success(let samples):
            let stamp = clock.stamp(arrival: arrival, frames: samples.count / 2)
            lock.unlock()
            onSamples?(samples, stamp)
        case .failure(let why):
            let first = !reportedUnusable
            reportedUnusable = true
            lock.unlock()
            if first { onUnusable?(.badFormat(why.words)) }
        }
    }

    func onOneWayAudioRawDataReceived(_ data: ZoomSDKAudioRawData?, userID: UInt32) {
        guard let handler = onVoiceSamples, let data, let buffer = data.getBuffer() else { return }
        lock.lock()
        let wanted = running && userID != localUserID
        lock.unlock()
        guard wanted else { return }
        // A format the mixed stream accepted is accepted here; a bad block is just skipped.
        guard case .success(let samples) = MeetingAudioPCM.floats(
            bytes: UnsafeRawBufferPointer(start: buffer, count: Int(data.getBufferLen())),
            sampleRate: data.getSampleRate(), channels: data.getChannelNum()) else { return }
        let arrival = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        lock.lock()
        guard running else { lock.unlock(); return }
        var voiceClock = voiceClocks[userID] ?? MeetingAudioClock()
        let stamp = voiceClock.stamp(arrival: arrival, frames: samples.count / 2)
        voiceClocks[userID] = voiceClock
        lock.unlock()
        handler(userID, samples, stamp)
    }
    func onOneWayAudioRawDataReceived(_ data: ZoomSDKAudioRawData?, nodeID: UInt32) {}
    /// The old form has no sharer: nothing to name, nothing to skip the owner by (R10.1).
    func onShareAudioRawDataReceived(_ data: ZoomSDKAudioRawData?) {}

    /// Computer sound shared with a screen (R10). Zoom sends it apart from the mixed stream.
    func onShareAudioRawDataReceived(_ data: ZoomSDKAudioRawData?, userID: UInt32) {
        guard let handler = onShareSamples, let data, let buffer = data.getBuffer() else { return }
        lock.lock()
        let wanted = running && SharedSoundRules.accepts(userID: userID, localUserID: localUserID)
        lock.unlock()
        guard wanted else { return }
        guard case .success(let samples) = MeetingAudioPCM.floats(
            bytes: UnsafeRawBufferPointer(start: buffer, count: Int(data.getBufferLen())),
            sampleRate: data.getSampleRate(), channels: data.getChannelNum()) else { return }
        let arrival = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        lock.lock()
        guard running else { lock.unlock(); return }
        let stamped = shareClocks.stamp(userID: userID, arrival: arrival, frames: samples.count / 2)
        lock.unlock()
        if stamped.isFirst {
            Self.note("Shared sound: first block from Zoom user \(userID) (\(samples.count / 2) frames). Share audio arrives on its own callback.")
        }
        handler(userID, samples, stamped.seconds)
    }
    func onOneWayInterpreterAudioRawDataReceived(_ data: ZoomSDKAudioRawData, strLanguageName languageName: String) {}
}
