//
//  HelperTalkRules.swift
//
//  The pure decisions of talk-back playback (`HelperSpeaker`, `HelperController`).
//
import Foundation

/// How the last spell of talk-back went, as numbers for the log.
struct TalkStats: Equatable {
    var mostQueuedMs = 0
    var leftOutMs = 0
    var shortenedMs = 0
    /// The longest piece the echo-cancelled microphone came in; 0 when it was not used.
    var micChunkMs = 0

    mutating func took(queuedFrames: Int, frames: Int, plan: TalkRules.Play) {
        mostQueuedMs = max(mostQueuedMs, queuedFrames / 48)
        switch plan {
        case .all: break
        case .skip: leftOutMs += frames / 48
        case .shorter(let n): shortenedMs += n / 48
        }
    }
}

enum TalkRules {
    /// How long the speaker path stays open after `talk.off`: what is already queued plays out instead of being cut off,
    /// and the next press starts at once (opening it with echo cancellation takes about a second).
    static let lingerSeconds = 8.0
    /// Audio the host sent just before `talk.off` can arrive just after it (two connections).
    static let lateAudioSeconds = 0.5
    /// Voice waiting to be played past this is dropped. It must hold what arrives while the speaker path opens.
    static let maxQueuedSeconds = 3.0
    /// CR50: up to `targetSeconds` waiting is left alone; past it silence is left out; past `highSeconds` (a bad network
    /// allows this much) voice is shortened by a fifth, and past `farSeconds` (a slow opening) by a third.
    static let targetSeconds = 0.06
    static let highSeconds = 0.12
    static let farSeconds = 0.6
    /// A block this quiet (root of the mean square) carries no words.
    static let silentLevel: Float = 0.01

    enum Play: Equatable {
        case all
        case skip
        /// Play the block with this many samples taken out of its middle.
        case shorter(Int)
    }

    /// What to do with a block of `frames` when `queuedFrames` already wait. The first word is never left out: with
    /// nothing waiting everything plays, and what a slow opening queued up is played, only faster.
    static func plan(queuedFrames: Int, block: [Float]) -> Play {
        let queued = Double(queuedFrames) / 48_000
        if queued > maxQueuedSeconds { return .skip }
        if queued <= targetSeconds { return .all }
        if level(block) < silentLevel { return .skip }
        if queued > farSeconds { return .shorter(block.count / 3) }
        return queued > highSeconds ? .shorter(block.count / 5) : .all
    }

    static func level(_ block: [Float]) -> Float {
        (block.reduce(0) { $0 + $1 * $1 } / Float(max(block.count, 1))).squareRoot()
    }

    /// `block` without `remove` of its samples, cut from the middle with a short cross-fade so nothing clicks.
    static func shortened(_ block: [Float], by remove: Int) -> [Float] {
        let fade = min(240, (block.count - remove) / 2)
        guard remove > 0, fade > 0 else { return block }
        let cut = (block.count - remove - fade) / 2
        var out = Array(block[..<cut])
        for i in 0..<fade {
            let t = Float(i + 1) / Float(fade + 1)
            out.append(block[cut + i] * (1 - t) + block[cut + remove + i] * t)
        }
        out.append(contentsOf: block[(cut + remove + fade)...])
        return out
    }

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
