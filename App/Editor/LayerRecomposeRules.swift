//
//  LayerRecomposeRules.swift
//  Greenroom
//
//  The pure parts of "Edit from layers" that the one engine still reads (docs/specs/editor-layers.md): how a composition
//  time becomes a time in the take, the scene in force at a time (where the screen sits in its file), and where the plate is
//  cropped. Whether a take can be edited is `TakeFolder.read`'s capabilities. Foundation and CoreGraphics only; the tests
//  compile this file as it is.
//

import CoreGraphics
import Foundation

// MARK: Time mapping (R4)

/// Composition time to recording time, through the kept pieces and the speed ranges.
struct LayerTimeMap: Equatable {
    /// One kept piece of the take (segment 0). `editedStart` is where it begins on the edited domain (every kept
    /// piece of every segment, end to end, before speed); `sourceStart` is where it reads the MP4, seconds.
    struct Piece: Equatable {
        var editedStart: Double
        var length: Double
        var sourceStart: Double
    }

    var pieces: [Piece]
    /// Speed ranges on the edited domain, in order and not overlapping (what `EditComposition.build` bakes in).
    var speed: [EditSpeedRange]
    /// Where the take's first picture sits on the MP4's own timeline (`firstVideoTime`).
    var videoStart: Double

    /// Undoes the speed ranges: the edited time that lands at final time `f`. The inverse of
    /// `EditTimeline.finalTime(fromEdited:ranges:)`, which only ever increases.
    func editedTime(fromFinal f: Double) -> Double {
        guard f > 0 else { return 0 }
        var saved = 0.0
        for range in speed {
            let finalStart = range.start - saved
            if f <= finalStart { break }
            let finalEnd = finalStart + (range.end - range.start) / range.factor
            if f < finalEnd { return range.start + (f - finalStart) * range.factor }
            saved += (range.end - range.start) * (1 - 1 / range.factor)
        }
        return f + saved
    }

    /// R4.1, R4.2, R4.4: nil inside a joined clip or past the last piece.
    func recordingTime(atFinal f: Double) -> Double? {
        let edited = editedTime(fromFinal: f)
        // The later piece owns a boundary: the last piece that starts at or before `edited`.
        guard let piece = pieces.last(where: { $0.editedStart <= edited + 1e-9 }),
              edited < piece.editedStart + piece.length + 1e-9 else { return nil }
        return max(0, piece.sourceStart + (edited - piece.editedStart) - videoStart)
    }

    /// Where a moment of the take lands in the finished video: once for each kept piece that holds it, none when it was cut.
    func finalTimes(atRecording t: Double) -> [Double] {
        let source = t + videoStart
        return pieces.filter { source >= $0.sourceStart && source <= $0.sourceStart + $0.length }
            .map { EditTimeline.finalTime(fromEdited: $0.editedStart + (source - $0.sourceStart), ranges: speed) }
    }

    /// The preview plays whole files, no speed, so its map is the file's own time (R4.3).
    static func whole(duration: Double, videoStart: Double) -> LayerTimeMap {
        LayerTimeMap(pieces: [Piece(editedStart: 0, length: duration, sourceStart: 0)], speed: [], videoStart: videoStart)
    }
}

// MARK: The scene at a time (R5.1, R5.2)

/// The scenes in force, folded once, so a frame's lookup is a binary search and not a replay of every event.
struct LayerSceneIndex {
    private var times: [Double] = []
    private var scenes: [LayerScene] = []

    /// The same fold as `LayerTimeline.scene(at:)` (the snapshot, then each change), done once in order.
    init(events: [LayerEvent]) {
        var values: [String: LayerValue]?
        func commit(_ t: Double) {
            guard let values, let data = try? JSONEncoder().encode(values),
                  let scene = try? JSONDecoder().decode(LayerScene.self, from: data) else { return }
            if let last = times.last, last == t { scenes[scenes.count - 1] = scene }
            else if scenes.last != scene { times.append(t); scenes.append(scene) }
        }
        let ordered = events.enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map(\.element)
        var index = 0
        while index < ordered.count {
            let t = ordered[index].t
            while index < ordered.count, ordered[index].t == t {
                let event = ordered[index]
                switch event.type {
                case "snapshot": values = event.fields
                case "scene":
                    if var v = values {
                        for (key, value) in event.fields { v[key] = value == .null ? nil : value }
                        values = v
                    }
                default: break
                }
                index += 1
            }
            commit(t)
        }
    }

    var isEmpty: Bool { scenes.isEmpty }

    /// The scenes in force as (start, scene), in time order: a scene holds until the next one starts. For stage 3's
    /// reports (where the take had a mask, docs/specs/editor-layers.md R13).
    var spans: [(start: Double, scene: LayerScene)] { zip(times, scenes).map { ($0, $1) } }

    /// An event is stamped with its tick's own time; the frame it changed is stamped at the nearest frame, up
    /// to half a frame (at 30 fps) away. A frame at `t` therefore takes the scene in force half a frame later,
    /// so the frame a change was made on shows the change (R5.5). Just under half a frame, so the next
    /// frame's change is never taken early.
    static let frameSlack = 1.0 / 60 - 0.0001

    /// R5.5: the scene a frame stamped `t` shows.
    func scene(forFrameAt t: Double) -> LayerScene? { scene(at: t + Self.frameSlack) }

    /// The scene in force at `t` (an event at exactly `t` applies); nil before the snapshot.
    func scene(at t: Double) -> LayerScene? {
        var low = 0, high = times.count
        while low < high {
            let mid = (low + high) / 2
            if times[mid] <= t { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : scenes[low - 1]
    }
}

// MARK: The plate (R6.2)

enum LayerPlateCrop {
    /// Where the screen is on the plate, as a Core Image rect (bottom-left origin) in whole pixels, clamped to
    /// the plate. Nil when there is no screen on it.
    static func cropRect(plateRect: LayerRect?, plateSize: CGSize) -> CGRect? {
        guard let plateRect, plateRect.width > 0, plateRect.height > 0 else { return nil }
        let minX = max(0, plateRect.x.rounded()), maxX = min(Double(plateSize.width), (plateRect.x + plateRect.width).rounded())
        let minY = max(0, plateRect.y.rounded()), maxY = min(Double(plateSize.height), (plateRect.y + plateRect.height).rounded())
        guard maxX - minX >= 1, maxY - minY >= 1 else { return nil }
        return CGRect(x: minX, y: Double(plateSize.height) - maxY, width: maxX - minX, height: maxY - minY)
    }
}
