//
//  OwnSharedSoundRules.swift
//  Greenroom
//
//  The pure parts of "My shared sound" (docs/specs/meeting-audio.md R11): the
//  owner's own computer sound while they share. What to capture for each kind
//  of share, what to leave out, the PCM Zoom's share audio source takes, the
//  gate for the take's mix. Foundation only; the tests compile this file as it is.
//

import Foundation

enum OwnSharedSoundRules {
    /// What is shared, as far as sound is concerned (a mirror of `ShareTarget.Kind`).
    enum ShareKind: Equatable { case display, app, window, whiteboard, nothing }

    enum Capture: Equatable {
        /// An app or a window: that app's sound only.
        case thatAppOnly
        /// A whole screen: the Mac's sound, Greenroom and Zoom left out.
        case wholeMac
        case nothing
    }

    static let ownerLabel = "You"

    /// R11.1
    static func capture(for kind: ShareKind) -> Capture {
        switch kind {
        case .app, .window: return .thatAppOnly
        case .display: return .wholeMac
        case .whiteboard, .nothing: return .nothing
        }
    }

    /// R11.2: the screen's stream asks for sound exactly when there is something to hear.
    static func wantsCapture(for kind: ShareKind) -> Bool { capture(for: kind) != .nothing }

    /// R11.2: whether a share change needs the capture to start, stop or change what it hears.
    static func capture(changesFrom old: ShareKind, to new: ShareKind) -> Bool {
        guard old != new else { return false }
        return capture(for: old) != .nothing || capture(for: new) != .nothing
    }

    /// R11.2: an app whose sound never goes into the share: Greenroom itself and every Zoom process
    /// (the meeting is played by them, so letting it in would echo it back).
    static func isExcluded(bundleID: String, own: String) -> Bool {
        if !own.isEmpty, bundleID == own { return true }
        return bundleID.hasPrefix("us.zoom.")
    }

    /// R11.3: 16-bit little-endian interleaved stereo for Zoom, clipped at full scale. A trailing half
    /// frame is dropped, so the byte count is always a multiple of four (and even, as Zoom asks).
    static func int16Bytes(_ stereo: [Float]) -> Data {
        let frames = stereo.count / 2
        var out = [Int16](repeating: 0, count: frames * 2)
        for i in 0..<(frames * 2) {
            let v = stereo[i]
            if v.isNaN { continue }
            out[i] = Int16(max(-32_767, min(32_767, (v * 32_768).rounded())))
        }
        return out.withUnsafeBytes { Data($0) }
    }

    /// R11.3: only a running share channel takes sound.
    static func sendsToZoom(channelRunning: Bool) -> Bool { channelRunning }

    /// R11.4: into the take's mix with the meeting's audio setting, no participant permission needed.
    static func wantsMix(includeMeetingAudio: Bool) -> Bool { includeMeetingAudio }

    /// Which separate tracks a take writes (R11.5, R11.10). Pure: mode, the two settings, nothing else.
    /// `others` = the meeting's per-person voices, the owner's microphone and other people's shared sound;
    /// `ownShare` = "Shared sound - You". In a meeting the own-share track rides with the voices; in Record
    /// mode (no meeting, no other people) it is the only track, and the owner's microphone is not one.
    struct TakeTracks: Equatable {
        var others: Bool
        var ownShare: Bool
    }

    static func takeTracks(meetingAudioWanted: Bool, recordOnly: Bool,
                           includeMeetingAudio: Bool, saveEachVoice: Bool) -> TakeTracks {
        if recordOnly {
            return TakeTracks(others: false, ownShare: includeMeetingAudio && saveEachVoice)
        }
        let voices = VoiceRules.wantsVoices(meetingAudioWanted: meetingAudioWanted, saveEachVoice: saveEachVoice)
        return TakeTracks(others: voices, ownShare: voices)
    }

    /// R11.10: the owner's microphone file exists only with the meeting's voices, never in Record mode.
    static func writesOwnerMicrophoneTrack(others: Bool) -> Bool { others }
}

