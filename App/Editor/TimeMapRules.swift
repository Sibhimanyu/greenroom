//
//  TimeMapRules.swift
//  Greenroom
//
//  The time map of a finished video as pure arithmetic (Foundation only, Tests/TimeMapRulesTests.swift). Every timed item of a
//  session keeps its take time (`take_no`, `take_ms` on the take's clock: milliseconds from its first picture, pauses removed);
//  an edit never moves one. A video that Greenroom makes carries a map from the take clock to its own clock, and the web places an
//  item by looking it up in the map of the video it plays.
//
//      {"v":1,"length":118.4,"segs":[
//         {"takeNo":1,"take":"Take 1.mp4","src":[2000,61000],"out":0,"rate":1},
//         {"media":"intro.mp4","out":73.5,"len":5}]}
//
//  `src` is take milliseconds, `out` and `len` are seconds of the video, `rate` is how many times faster the stretch plays. Segments
//  may sit in any order in the output, so cuts, reordering, speed, joined takes, inserted media and section clips are one shape.
//
//  Spec: docs/specs/time-maps.md (TM1 to TM8). The web side is `server/short-link/site/app/rules.js` (takeToOut, outToTake).
//
import Foundation

struct TimeMap: Codable, Equatable, Sendable {
    struct Segment: Codable, Equatable, Sendable {
        /// A take's stretch: which take (1-based, as the ledger numbers them), its file name, and the span of its clock in milliseconds.
        var takeNo: Int?
        var take: String?
        var src: [Int]?
        /// Inserted media (a joined clip or another file): it holds no items.
        var media: String?
        var len: Double?
        /// Where this stretch starts in the video, seconds.
        var out: Double
        var rate: Double?

        var speed: Double { rate ?? 1 }
        var isMedia: Bool { media != nil }
        /// Where it ends in the video, seconds.
        var outEnd: Double {
            if isMedia { return out + (len ?? 0) }
            guard let src, src.count == 2 else { return out }
            return out + Double(src[1] - src[0]) / 1000 / speed
        }
    }

    var v = 1
    var length: Double
    var segs: [Segment]
}

/// Where one file of an edit came from: a take (with its number and where its first picture sits on the MP4's own clock) or other media.
struct TimeMapSource: Equatable, Sendable {
    var takeNo: Int?
    var name: String
    /// `EditComposition.firstVideoTime` of the take's video, seconds (0 for an ordinary file).
    var videoStart: Double = 0

    static func take(_ no: Int, name: String, videoStart: Double = 0) -> TimeMapSource { TimeMapSource(takeNo: no, name: name, videoStart: videoStart) }
    static func media(_ name: String) -> TimeMapSource { TimeMapSource(takeNo: nil, name: name) }
}

enum TimeMapRules {
    /// Keep sidecar and column sizes in check (the server cleans the same limits: appsail/timemap-rules.js).
    static let maxSegments = 2000
    static let sidecarExtension = "timemap.json"

    private static func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    // MARK: Making a map

    /// The map of an edit: the kept `pieces` (in order), the speed ranges on the edited domain, and where each file came from
    /// (`sources[i]` for the pieces of segment `i`). A piece is split where a speed range starts or ends, so each segment has one speed.
    static func make(timeline: EditTimeline, sources: [TimeMapSource]) -> TimeMap {
        make(pieces: timeline.pieces, speed: timeline.speedRanges, sources: sources)
    }

    static func make(pieces: [EditSequence.Piece], speed: [EditSpeedRange], sources: [TimeMapSource]) -> TimeMap {
        var segs: [TimeMap.Segment] = []
        var edited = 0.0
        for piece in pieces {
            let pieceEnd = edited + piece.length
            // The breakpoints inside the piece: its own ends and every speed edge that falls strictly inside.
            var cuts = [edited, pieceEnd]
            for range in speed {
                for edge in [range.start, range.end] where edge > edited + 1e-9 && edge < pieceEnd - 1e-9 { cuts.append(edge) }
            }
            cuts.sort()
            for (a, b) in zip(cuts, cuts.dropFirst()) where b - a > 1e-9 {
                let mid = (a + b) / 2
                let rate = speed.first { mid > $0.start && mid < $0.end }?.factor ?? 1
                let out = EditTimeline.finalTime(fromEdited: a, ranges: speed)
                let fileStart = piece.srcStart + (a - edited)
                let fileEnd = piece.srcStart + (b - edited)
                let source = sources.indices.contains(piece.segmentIndex) ? sources[piece.segmentIndex] : TimeMapSource.media("clip")
                guard let takeNo = source.takeNo else {
                    segs.append(.init(takeNo: nil, take: nil, src: nil, media: source.name, len: r3((b - a) / rate), out: r3(out), rate: nil))
                    continue
                }
                // The take's clock starts at its first picture. A stretch before that is not on the clock: it starts where the picture does.
                var startMs = Int(((fileStart - source.videoStart) * 1000).rounded())
                let endMs = Int(((fileEnd - source.videoStart) * 1000).rounded())
                var outStart = out
                if startMs < 0 { outStart += Double(-startMs) / 1000 / rate; startMs = 0 }
                guard endMs > startMs else { continue }
                segs.append(.init(takeNo: takeNo, take: source.name, src: [startMs, endMs], media: nil, len: nil, out: r3(outStart),
                                  rate: abs(rate - 1) < 1e-9 ? 1 : r3(rate)))
            }
            edited = pieceEnd
        }
        return TimeMap(length: r3(EditTimeline.finalTime(fromEdited: edited, ranges: speed)), segs: merged(segs))
    }

    /// Neighbouring stretches of one take that continue each other at the same speed become one.
    static func merged(_ segs: [TimeMap.Segment]) -> [TimeMap.Segment] {
        var out: [TimeMap.Segment] = []
        for s in segs {
            if var last = out.last, !last.isMedia, !s.isMedia, last.takeNo == s.takeNo, last.take == s.take, last.speed == s.speed,
               let a = last.src, let b = s.src, abs(a[1] - b[0]) <= 1, abs(last.outEnd - s.out) < 0.002 {
                last.src = [a[0], b[1]]
                out[out.count - 1] = last
            } else {
                out.append(s)
            }
        }
        return out
    }

    /// The recording as it is: video second `t` is take millisecond `t * 1000`.
    static func identity(length: Double, takeNo: Int = 1, take: String? = nil) -> TimeMap? {
        guard length > 0, length.isFinite else { return nil }
        return TimeMap(length: r3(length), segs: [.init(takeNo: takeNo, take: take, src: [0, Int((length * 1000).rounded())], media: nil, len: nil, out: 0, rate: 1)])
    }

    /// A section clip: the file starts at `clipStartMs` of the take (a keyframe, a little before the section) and ends at `endMs`.
    static func section(clipStartMs: Int, endMs: Int, takeNo: Int = 1) -> TimeMap? {
        let start = max(0, clipStartMs)
        guard endMs > start else { return nil }
        return TimeMap(length: r3(Double(endMs - start) / 1000),
                       segs: [.init(takeNo: max(1, takeNo), take: nil, src: [start, endMs], media: nil, len: nil, out: 0, rate: 1)])
    }

    // MARK: Looking up

    /// The video second of a moment on take `takeNo`'s clock; nil when the video does not keep it (cut, or another take).
    static func outSeconds(_ map: TimeMap, takeNo: Int, ms: Int) -> Double? {
        let segs = map.segs.filter { !$0.isMedia && $0.takeNo == takeNo && $0.src?.count == 2 }.sorted { $0.out < $1.out }
        let hit = segs.first { ms >= $0.src![0] && ms < $0.src![1] } ?? segs.first { ms == $0.src![1] }
        guard let s = hit else { return nil }
        return s.out + Double(ms - s.src![0]) / 1000 / s.speed
    }

    /// The take moment at video second `t`; nil inside inserted media or past the end.
    static func takeMoment(_ map: TimeMap, atOut t: Double) -> (takeNo: Int, ms: Int)? {
        guard t >= 0, let s = map.segs.first(where: { t >= $0.out && t < $0.outEnd }), !s.isMedia, let src = s.src, let no = s.takeNo else { return nil }
        return (no, Int((Double(src[0]) + (t - s.out) * s.speed * 1000).rounded()))
    }

    // MARK: The sidecar

    /// `<video>.timemap.json` beside a finished video (its extension replaced).
    static func sidecarURL(forVideo url: URL) -> URL { url.deletingPathExtension().appendingPathExtension(sidecarExtension) }

    static func encode(_ map: TimeMap) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(map)
    }

    static func decode(_ data: Data) -> TimeMap? {
        guard let map = try? JSONDecoder().decode(TimeMap.self, from: data), map.v == 1, !map.segs.isEmpty, map.segs.count <= maxSegments else { return nil }
        return map
    }

    /// The map as a JSON object for a request body (nil when it cannot be encoded).
    static func jsonObject(_ map: TimeMap) -> Any? {
        guard let data = encode(map) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    /// Take number of `file` among the session's takes (`takes`, in time order): the number the session gave the file
    /// (`mapping`, session.json), else its place by date, as the editor numbers the open take. Nil for a clip or any other file.
    static func takeNumber(of file: URL, takes: [URL], mapping: [LiveTruthRules.TakeRef] = []) -> Int? {
        guard let take = takes.first(where: { $0.standardizedFileURL == file.standardizedFileURL }) else { return nil }
        return LiveTruthRules.openTakeNo(mapping: mapping, open: take.lastPathComponent, takesByDate: takes.map(\.lastPathComponent))
    }

    /// Where each file of an edit came from: a file that is one of the session's takes is that take; anything else is inserted media.
    static func sources(files: [URL], takes: [URL], videoStarts: [Double], mapping: [LiveTruthRules.TakeRef] = []) -> [TimeMapSource] {
        files.enumerated().map { i, url in
            let start = videoStarts.indices.contains(i) ? videoStarts[i] : 0
            if let no = takeNumber(of: url, takes: takes, mapping: mapping) { return .take(no, name: url.lastPathComponent, videoStart: start) }
            return .media(url.lastPathComponent)
        }
    }
}
