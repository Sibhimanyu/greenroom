//
//  HelperTalkRules.swift
//
//  The pure decisions of talk-back playback (`HelperSpeaker`, `HelperController`).
//
import Foundation

enum TalkRules {
    /// How long the speaker path stays open after `talk.off`: what is already queued plays out instead of being cut off,
    /// and the next press starts at once (opening it with echo cancellation takes about a second).
    static let lingerSeconds = 8.0
    /// Audio the host sent just before `talk.off` can arrive just after it (two connections).
    static let lateAudioSeconds = 0.5
    /// Voice waiting to be played past this is dropped. It must hold what arrives while the speaker path opens.
    static let maxQueuedSeconds = 3.0

    static func accepts(queuedFrames: Int) -> Bool { Double(queuedFrames) / 48_000 <= maxQueuedSeconds }

    /// Muted, or the volume is all the way down.
    static func outputIsSilent(muted: Bool?, volume: Float?) -> Bool { muted == true || (volume ?? 1) <= 0.001 }

    static let silentWords = "The sound is muted or at zero, so the control room cannot be heard. Turn the volume up."

    /// The echo-cancelled voice is the first channel of the voice-processing input, which has several (9 on a MacBook Pro).
    /// `AVAudioConverter` turns such a layout into silence when asked for mono, so the channel is taken by hand.
    static func firstChannel(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int, interleavedStride: Int) -> [Float] {
        let source = channels[0]
        return (0..<frames).map { source[$0 * interleavedStride] }
    }
}
