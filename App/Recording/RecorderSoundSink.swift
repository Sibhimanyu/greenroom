//
//  RecorderSoundSink.swift
//  Greenroom
//
//  The sound router's adapter for the take (docs/specs/meeting-audio.md, "One router for every sound"): the mix lanes
//  and the take's own voice files, through the recorder's audio entry points. The router has decided; the recorder still
//  keeps its own guards (a lane that was never started takes nothing).
//

import Foundation

final class RecorderSoundSink: SoundSinkAdapter {
    private weak var recorder: SessionRecorder?
    init(recorder: SessionRecorder) { self.recorder = recorder }

    func deliver(_ block: SoundBlock, to sink: SoundRoutes.Sink) {
        guard let recorder else { return }
        switch sink {
        case .mixMac: recorder.appendMix(.system, block.samples, at: block.time)
        case .mixMeeting: recorder.appendMix(.meeting, block.samples, at: block.time)
        case .mixShare: recorder.appendMix(.share, block.samples, at: block.time)
        case .trackVoice: recorder.appendTrack(.user(block.speaker), block.samples, at: block.time)
        case .trackSharedSound: recorder.appendTrack(.sharedSound(block.speaker), block.samples, at: block.time)
        case .trackOwnShare: recorder.appendTrack(.ownSharedSound, block.samples, at: block.time)
        case .zoomShareAudio, .zoomMicrophone: break
        }
    }

    func retire(_ sink: SoundRoutes.Sink) {}
}
