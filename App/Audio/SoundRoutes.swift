//
//  SoundRoutes.swift
//  Greenroom
//
//  The one pure decision of where every sound goes (docs/specs/meeting-audio.md, "One router for every sound";
//  studio-recording R69.5). Facts in (the take, the meeting's feed, the share and how it is delivered), a table out:
//  for each source, the sinks that get it. `SoundRouter` applies the table; nothing else decides a route.
//  It folds the answers of `SharedSoundRules`, `OwnSharedSoundRules` and `ShareDeliveryRules` into one place.
//  The owner's own microphone is not routed here: the recorder reads it itself (`MicrophoneTap`, MicRules), and
//  Zoom keeps its own microphone unless the owner's shared sound rides in it (`ZoomOwnSoundRoute`). Foundation only.
//

import Foundation

enum SoundRoutes {

    /// Where a block comes from.
    enum Source: Int, CaseIterable, Equatable {
        /// The Mac's sound, from the screen capture (when no share sound is captured).
        case macSound
        /// The owner's own computer sound while they share (meeting-audio R11).
        case ownShare
        /// Everyone else, Zoom's raw mixed audio (R2).
        case meeting
        /// One person's own stream from Zoom (recording-voices-and-chat R2).
        case voice
        /// Computer sound someone else shares (R10).
        case othersShare
    }

    /// Where a block can end up.
    enum Sink: Int, CaseIterable, Equatable, Hashable {
        /// Zoom's share audio source: the share channel carries it (R11.3).
        case zoomShareAudio
        /// Mixed into the microphone sent to Zoom, once (studio-recording R69.5).
        case zoomMicrophone
        /// The take's mix lanes (`AudioMixer`).
        case mixMac, mixMeeting, mixShare
        /// The take's own files, one per voice (recording-voices-and-chat).
        case trackVoice, trackSharedSound, trackOwnShare
    }

    /// The take's mix and track sinks.
    static let recorderSinks: [Sink] = [.mixMac, .mixMeeting, .mixShare, .trackVoice, .trackSharedSound, .trackOwnShare]
    static let trackSinks: [Sink] = [.trackVoice, .trackSharedSound, .trackOwnShare]

    struct Facts: Equatable {
        // The take
        /// A take is rolling (before it, only the Mac's sound reaches the clip buffer).
        var recording = false
        /// The take is paused: its own files take nothing (the mix drops paused time downstream).
        var paused = false
        /// A room keeps its last minutes: the mix is made while nothing records.
        var buffering = false
        /// Record mode: no meeting, no other people.
        var recordOnly = false
        var recordsMacSound = false
        /// "Include meeting audio" (the setting that also admits the owner's shared sound).
        var includeMeetingAudio = false
        var saveEachVoice = false
        /// The meeting is live (the stage is up in a meeting).
        var meetingLive = false
        // The meeting's feed
        /// Zoom's raw audio is flowing into the router (started, permission allows, not halted).
        var feedFlowing = false
        /// The take's separate voices were given up (a refusal, the host took the permission back): they stay off for the take.
        var voicesDropped = false
        // The share
        var share = ShareDeliveryRules.State()
        var shareKind = OwnSharedSoundRules.ShareKind.nothing
        /// Zoom's share channel is up.
        var shareChannelRunning = false
        /// Zoom's microphone is ours already (the tap runs and the external microphone is installed).
        var microphoneRouteReady = false
    }

    /// What the take keeps, decided from the settings once. The recorder's `records...` flags are set from it.
    struct TakePlan: Equatable {
        var meetingAudio: Bool
        var shareSoundMix: Bool
        /// The meeting's voices and other people's shared sound as files, and "Shared sound - You" with them in a meeting.
        var voices: Bool
        /// Record mode: "Shared sound - You" is the only file.
        var ownShareTrackAlone: Bool
        /// "Shared sound - You" exists at all.
        var ownShareTrack: Bool
    }

    static func takePlan(_ f: Facts) -> TakePlan {
        let meetingAudio = MeetingAudioRules.shouldStart(meetingLive: f.meetingLive, recordOnly: f.recordOnly,
                                                         settingOn: f.includeMeetingAudio, recording: true)
        let tracks = OwnSharedSoundRules.takeTracks(meetingAudioWanted: meetingAudio, recordOnly: f.recordOnly,
                                                    includeMeetingAudio: f.includeMeetingAudio, saveEachVoice: f.saveEachVoice)
        return TakePlan(meetingAudio: meetingAudio,
                        shareSoundMix: OwnSharedSoundRules.wantsMix(includeMeetingAudio: f.includeMeetingAudio),
                        voices: tracks.others,
                        ownShareTrackAlone: tracks.ownShare && f.recordOnly,
                        ownShareTrack: tracks.ownShare)
    }

    /// Where the owner's shared sound goes in the meeting (R69.5, R11.3). Never both. Until the microphone route is up the
    /// sound stays out of the meeting; the take keeps it either way.
    static func zoomDestination(_ f: Facts) -> ShareDeliveryRules.SoundDestination {
        let wanted = ShareDeliveryRules.soundDestination(f.share, shareChannelRunning: f.shareChannelRunning)
        if wanted == .microphone, !f.microphoneRouteReady { return .none }
        return wanted
    }

    /// The table: for every source, the sinks that get it, in a fixed order.
    static func routes(_ f: Facts) -> [Source: [Sink]] {
        let plan = takePlan(f)
        let feedUp = f.feedFlowing
        let voicesUp = plan.voices && feedUp && !f.voicesDropped
        var table: [Source: [Sink]] = [:]

        table[.macSound] = f.recordsMacSound ? [.mixMac] : []

        var ownShare: [Sink] = []
        if OwnSharedSoundRules.wantsCapture(for: f.shareKind) {
            switch zoomDestination(f) {
            case .shareChannel: ownShare.append(.zoomShareAudio)
            case .microphone: ownShare.append(.zoomMicrophone)
            case .none: break
            }
            if f.buffering, !f.recording, plan.shareSoundMix { ownShare.append(.mixShare) }
            if f.recording {
                if plan.shareSoundMix { ownShare.append(.mixShare) }
                if plan.ownShareTrack, !f.voicesDropped, !f.paused { ownShare.append(.trackOwnShare) }
            }
        }
        table[.ownShare] = ownShare

        // A room's buffer of the last minutes takes the mix a recording would, and no track of anybody.
        let mixing = f.recording || f.buffering
        table[.meeting] = mixing && feedUp && plan.meetingAudio ? [.mixMeeting] : []
        table[.voice] = f.recording && voicesUp && !f.paused ? [.trackVoice] : []
        var others: [Sink] = []
        if mixing, SharedSoundRules.wantsMix(meetingAudioWanted: plan.meetingAudio, permissionAllowsFeeds: feedUp) { others.append(.mixShare) }
        if f.recording {
            if SharedSoundRules.wantsTrack(voicesWanted: plan.voices && !f.voicesDropped, permissionAllowsFeeds: feedUp), !f.paused {
                others.append(.trackSharedSound)
            }
        }
        table[.othersShare] = others
        return table
    }
}
