//
//  CoordinatorController+SessionRun.swift
//  Greenroom
//
//  The coordinator as `SessionRun`'s host: its phase, folder and log, and the effects a take triggers that live
//  elsewhere in the coordinator (sound routes, layer events, Zoom's audio, the clip store, the upload hand-off).
//  Thin on purpose: each method is a call to what was already here.
//

import Foundation

extension CoordinatorController: SessionRunHost {

    func notify(title: String, body: String) { Notifier.post(title: title, body: body) }

    func announceTakeStarted() {
        Notifier.post(title: "Recording started",
                      body: "Greenroom is recording the composite. \(ShortcutStore.phrase(.toggleRecording)) stops it.")
    }

    /// Warn about space BEFORE the tape rolls, and warn rather than refuse: running out mid-class loses the tail of a
    /// recording, but blocking the button loses the whole thing, and only the teacher knows whether this class is worth
    /// the risk. Auto-record comes through here too.
    func checkFreeSpace() {
        guard let free = SessionFolders.recordingsFreeBytes else { return }
        let readable = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        switch SessionFolders.spaceLevel(freeBytes: free) {
        case .critical:
            log("Only \(readable) free \u{2014} that may not last a full class. Recordings live in Documents/Greenroom.")
            Notifier.post(title: "Low disk space for recording",
                          body: "Only \(readable) free, which may not fit a full meeting.")
        case .low:
            log("\(readable) free \u{2014} room for roughly two more classes.")
        case .ok:
            break
        }
    }

    func prepareTake() -> TakeSettings {
        var settings = TakeSettings()
        settings.microphoneUID = micDeviceUID
        // One decision for what the take keeps (SoundRoutes.takePlan); the router routes from the same facts.
        let plan = freezeTakeSounds()
        settings.recordsSystemAudio = recordsMacSound
        settings.recordsMeetingAudio = plan.meetingAudio
        // The owner's own shared sound (meeting-audio R11): with the same setting, in a meeting and in Record mode.
        settings.recordsShareSound = plan.shareSoundMix
        // Separate voices and the chat (docs/specs/recording-voices-and-chat.md).
        settings.recordsVoices = plan.voices
        settings.recordsOwnShareTrack = plan.ownShareTrackAlone
        settings.voiceOwnerName = zoomChatClient.myName ?? ""
        settings.voiceOwnerUserID = zoomChatClient.myUserID ?? 0
        settings.voiceNameLookup = { [weak self] id, done in
            DispatchQueue.main.async { MainActor.assumeIsolated { done(self?.zoomChatClient.participantName(userID: id)) } }
        }
        settings.recordsChat = saveChatWithRecording && phase.stageLive && !recordOnlyActive
        settings.recordsReactions = settings.recordsChat   // R63.3: kept like the chat
        // A screen file, a camera file and the layout (docs/specs/recording-layers.md). Meetings and Record-only both.
        settings.recordsLayers = saveLayersForEditing
        meetingAudioRefusalShown = false
        return settings
    }

    func takeIsRolling(wantsMeetingAudio: Bool) {
        refreshSoundRoutes()
        if let recorder { startLayerEvents(recorder) }
        if wantsMeetingAudio, let recorder { startMeetingAudio(for: recorder) }
    }
}
