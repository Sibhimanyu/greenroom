//
//  ZoomSoundSink.swift
//  Greenroom
//
//  The sound router's adapter for Zoom (docs/specs/meeting-audio.md, "One router for every sound"). It takes the two Zoom
//  sinks: `.zoomShareAudio` (the share channel's audio source, only while Zoom asks for sound: `OwnSharedSoundRules.sendsToZoom`)
//  and `.zoomMicrophone` (the shared sound mixed into the microphone sent to Zoom, `ZoomOwnSoundRoute`). The router decides
//  which one is on; this only delivers. Zoom types stay in App/Zoom.
//

import Foundation

final class ZoomSoundSink: SoundSinkAdapter {
    private let shareAudio: ZoomShareAudioSource
    private let ownSound: ZoomOwnSoundRoute

    init(shareAudio: ZoomShareAudioSource, ownSound: ZoomOwnSoundRoute) {
        self.shareAudio = shareAudio
        self.ownSound = ownSound
    }

    func deliver(_ block: SoundBlock, to sink: SoundRoutes.Sink) {
        switch sink {
        case .zoomShareAudio:
            if OwnSharedSoundRules.sendsToZoom(channelRunning: shareAudio.isSending) { shareAudio.send(block.samples) }
        case .zoomMicrophone:
            ownSound.pushToMicrophone(block.samples)
        default: break
        }
    }

    func retire(_ sink: SoundRoutes.Sink) {
        if sink == .zoomMicrophone { ownSound.clearMicrophoneRing() }
    }
}
