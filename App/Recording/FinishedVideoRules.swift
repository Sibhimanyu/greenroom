//
//  FinishedVideoRules.swift
//  Greenroom
//
//  The decisions behind `FinishedVideo`, the one way any output gets its picture (docs/specs/studio-recording.md R63.6): does
//  the picture need chat and reactions drawn back in for a stretch of the take, and which take time does a finished frame come
//  from (a cut, a speed change, a joined take, a replay file that is only the tail of a take). Foundation only; the tests
//  compile this file as it is.
//
//  Spec: studio-recording R63.6
//

import Foundation

enum FinishedVideoRules {

    /// What an output does with the take's picture.
    enum Plan: Equatable {
        /// The picture already has everything (a take from before R63.6), or nothing shows in this stretch: used as recorded,
        /// so a cut can stay a lossless copy and an upload can send the file as it is.
        case asRecorded
        /// Chat or reactions show somewhere in this stretch: they are drawn into the picture.
        case drawOverlays
    }

    /// `range` is in take seconds (nil: the whole take).
    static func plan(timeline: ProgramLayoutTimeline?, edits: TimelineEdits, range: ClosedRange<Double>?,
                     floats: RoomFloats = RoomFloats()) -> Plan {
        overlaysShow(timeline: timeline, edits: edits, range: range, floats: floats) ? .drawOverlays : .asRecorded
    }

    /// True when the timeline asks for an overlay at some moment of `range`. A take with its overlays burned in (no timeline, or
    /// a timeline that says so) never does. Content can only APPEAR at an entry (a message shown, a reaction, a style change) and
    /// slides in over `OverlayRules.rowSlide`, so the moments to look at are the start of the range and a beat after each entry
    /// inside it (the end of the range at the latest).
    static func overlaysShow(timeline: ProgramLayoutTimeline?, edits: TimelineEdits, range: ClosedRange<Double>?,
                             floats: RoomFloats = RoomFloats()) -> Bool {
        // A room\u{2019}s rising reactions: any that is up somewhere in the stretch.
        let rising = floats.risen.contains { one in
            range.map { one.t < $0.upperBound && one.t + RoomFloatRules.life > $0.lowerBound } ?? true
        }
        if rising, timeline?.overlaysBurnedIn == false { return true }
        guard let timeline, !timeline.overlaysBurnedIn,
              timeline.entries.contains(where: { $0.chatShown != nil || $0.reaction != nil || $0.layout?.settings.chatPanel == true }) else { return false }
        // A message from before the take has a time before 0 (R133); the video has no such moment.
        func shows(at t: Double) -> Bool { OverlayPlaybackRules.frame(at: max(0, t), timeline: timeline, edits: edits) != nil }
        let beat = OverlayRules.rowSlide
        guard let range else { return timeline.entries.contains { shows(at: $0.t + beat) } }
        if shows(at: range.lowerBound) { return true }
        return timeline.entries.contains { $0.t > range.lowerBound && $0.t <= range.upperBound && shows(at: min($0.t + beat, range.upperBound)) }
    }

    // MARK: Which take time a frame comes from

    /// A file that is a tail of a take (a clip-buffer save): where its first frame sits in the take, given the take's time at
    /// the file's END and the file's length. Never before the start of the take.
    static func fileStart(endsAt takeSeconds: Double, fileDuration: Double) -> Double {
        max(0, takeSeconds - max(0, fileDuration))
    }

    /// The take time of each frame of a cut `range` out of a file: `fileStart` plus the range's start plus the time into the cut.
    static func takeTime(compositionTime: Double, rangeStart: Double, fileStart: Double) -> Double {
        fileStart + rangeStart + compositionTime
    }

    /// One time map per segment of an edit: the final (exported or previewed) time to that segment's own time, through the
    /// kept pieces and the speed ranges. A frame that belongs to another segment maps to nil in this one's map, so a joined
    /// take gets ITS chat and reactions at ITS times and the first take's are never drawn over it. `videoStart` is 0: the
    /// layout timeline counts from the file's first picture.
    static func segmentTimeMaps(pieces: [EditSequence.Piece], speed: [EditSpeedRange]) -> [Int: LayerTimeMap] {
        var mapped: [Int: [LayerTimeMap.Piece]] = [:]
        var edited = 0.0
        for p in pieces {
            mapped[p.segmentIndex, default: []].append(.init(editedStart: edited, length: p.length, sourceStart: p.srcStart))
            edited += p.length
        }
        return mapped.mapValues { LayerTimeMap(pieces: $0, speed: speed, videoStart: 0) }
    }
}
