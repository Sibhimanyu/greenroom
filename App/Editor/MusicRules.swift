//
//  MusicRules.swift
//  Greenroom
//
//  Where the background music is in the SAVED video (docs/specs/editor-redesign.md, "Preview matches export" PV2): its
//  start, how long it plays, its loops and its fades, all in final time (after cuts and speed). The rules are the ones
//  `VideoExporter.audioMix` places the file by; `MusicRulesTests` compares the two.
//

import Foundation

struct MusicPlacement: Equatable {
    /// Where it starts and ends in the saved video, seconds.
    let start: Double
    let end: Double
    /// The part of the audio FILE that is used.
    let clipStart: Double
    let clipLength: Double
    /// Each end's fade, seconds; 0 when there is none.
    let fade: Double

    var length: Double { end - start }

    /// `start` is in final time. `fileDuration` of 0 means not known yet. Nil when nothing of the music is heard.
    init?(videoDuration: Double, start: Double, clipStart: Double, clipEnd: Double, fileDuration: Double,
          loops: Bool, fades: Bool) {
        let from = max(0, clipStart)
        let clip = (fileDuration > 0 ? min(clipEnd, fileDuration) : clipEnd) - from
        let at = max(0, start)
        guard clip > 0.05, videoDuration - at > 0.05 else { return nil }
        var cursor = at
        repeat {
            let insert = min(clip, videoDuration - cursor)
            guard insert > 0.05 else { break }
            cursor += insert
        } while loops && cursor < videoDuration
        self.start = at
        self.end = min(cursor, videoDuration)
        self.clipStart = from
        self.clipLength = clip
        let placed = self.end - at
        // Fades never eat more than a third of the placed audio each.
        self.fade = fades && placed > 0.6 ? min(1.5, placed / 3) : 0
    }

    /// The second of the audio file heard at final time `t`; nil when the music is silent there.
    func fileTime(at t: Double) -> Double? {
        guard t >= start, t < end else { return nil }
        return clipStart + (t - start).truncatingRemainder(dividingBy: clipLength)
    }

    /// The fade's share of the chosen volume at final time `t` (0 to 1).
    func gain(at t: Double) -> Double {
        guard t >= start, t < end else { return 0 }
        guard fade > 0 else { return 1 }
        return max(0, min(1, (t - start) / fade, (end - t) / fade))
    }

    /// Dragging the music bar's left end: how far (final seconds) its start and the file's start move together, held
    /// inside the file and leaving half a second.
    static func leadTrim(wanted: Double, baseStart: Double, clipStart: Double, clipEnd: Double) -> Double {
        max(-min(baseStart, clipStart), min(wanted, clipEnd - clipStart - 0.5))
    }
}
