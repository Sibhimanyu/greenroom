//
//  CoordinatorController+Sound.swift
//  Greenroom
//
//  The coordinator's side of the sound router (docs/specs/meeting-audio.md, "One router for every sound"): builds it once per
//  session with its adapters, gathers the facts it decides from, and keeps it fresh. The sources (the screen capture, Zoom's
//  audio feed) deliver into it; nothing here knows which sink a sound reaches.
//

import Foundation

/// The settings a take freezes at its start (the recorder reads its flags once, so a setting turned mid-take waits for the next).
struct SoundTakeSettings: Equatable {
    var recordsMacSound = false
    var includeMeetingAudio = false
    var saveEachVoice = false
    var recordOnly = false
    var meetingLive = false
}

extension CoordinatorController {

    /// Once per session, with the recorder and Zoom as adapters.
    func makeSoundRouter(for recorder: SessionRecorder) -> SoundRouter {
        let zoomSink = ZoomSoundSink(shareAudio: zoomChatClient.shareAudio, ownSound: zoomChatClient.ownSound)
        let takeSink = RecorderSoundSink(recorder: recorder)
        var adapters: [SoundRoutes.Sink: SoundSinkAdapter] = [:]
        for sink in SoundRoutes.Sink.allCases {
            adapters[sink] = SoundRoutes.recorderSinks.contains(sink) ? takeSink : zoomSink
        }
        let router = SoundRouter(adapters: adapters, log: { [weak self] line in
            Task { @MainActor in self?.log(line) }
        })
        if RoomsSurface.isOn { router.meter = zoomChatClient.ownSound.meter }
        soundTake = SoundTakeSettings(recordsMacSound: recordsMacSound)
        soundFeedFlowing = false
        soundVoicesDropped = false
        router.update(soundFacts(router: router))
        return router
    }

    /// The session's facts as they are now.
    func soundFacts(router: SoundRouter? = nil) -> SoundRoutes.Facts {
        var f = SoundRoutes.Facts()
        f.recording = recorder?.isRecording ?? false
        f.buffering = roomKeepsLastFive
        f.paused = recorder?.isPaused ?? false
        f.recordOnly = soundTake.recordOnly
        f.recordsMacSound = soundTake.recordsMacSound
        f.includeMeetingAudio = soundTake.includeMeetingAudio
        f.saveEachVoice = soundTake.saveEachVoice
        f.meetingLive = soundTake.meetingLive
        f.feedFlowing = soundFeedFlowing
        f.voicesDropped = soundVoicesDropped
        f.share = shareDeliveryState
        f.shareKind = shareTarget.kind.soundKind
        if case .running = shareChannelState { f.shareChannelRunning = true }
        f.microphoneRouteReady = zoomChatClient.sharedSoundMicActive
        return f
    }

    /// Re-route from the facts now. Call whenever one changes.
    func refreshSoundRoutes() {
        let facts = soundFacts()
        soundRouter?.update(facts)
        // A room takes your shared sound out of its recording's microphone (day 30, `RoomCleanMic`).
        recorder?.sharedSoundInTake = roomIsOpen && SoundRoutes.routes(facts)[.ownShare]?.contains(.mixShare) == true
    }

    /// The take's flags for the recorder, from the same decision the routes are made from.
    /// `expectingGuests`: Record was pressed while a guest was being added, so the take is made ready for them.
    func freezeTakeSounds(expectingGuests: Bool = false) -> SoundRoutes.TakePlan {
        let sounds = RoomSessionRules.takeSounds(roomIsOpen: roomIsOpen, includeMeetingAudio: includeMeetingAudio,
                                                 saveEachVoice: saveEachVoice)
        soundTake = SoundTakeSettings(recordsMacSound: recordsMacSound, includeMeetingAudio: sounds.meetingAudio,
                                      saveEachVoice: sounds.eachVoice, recordOnly: recordOnlyActive && !expectingGuests,
                                      meetingLive: phase.stageLive || expectingGuests)
        soundFeedFlowing = false
        soundVoicesDropped = false
        return SoundRoutes.takePlan(soundFacts())
    }
}
