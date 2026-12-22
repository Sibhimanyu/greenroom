//
//  TimeMapExport.swift
//  Greenroom
//
//  The side of time maps that touches files (`TimeMapRules` is the arithmetic): where a take's first picture sits in its MP4,
//  which of the session's takes a file is, the map of an export and its `.timemap.json` sidecar. Spec: docs/specs/time-maps.md TM3 to TM6.
//
import AVFoundation
import Foundation

enum TimeMapExport {
    // MARK: where a take's clock starts

    /// `firstVideoTime` of a file, remembered, so a version can be saved without waiting for the file (`prime` fills it).
    private static let cache = NSCache<NSURL, NSNumber>()

    /// The first picture's place in the file, seconds; 0 until the file has been looked at (an ordinary file starts at 0 anyway).
    static func cachedVideoStart(of url: URL) -> Double { cache.object(forKey: url as NSURL)?.doubleValue ?? 0 }

    static func videoStart(of url: URL) async -> Double {
        if let hit = cache.object(forKey: url as NSURL) { return hit.doubleValue }
        var start = 0.0
        if let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first {
            start = await EditComposition.firstVideoTime(of: track)
        }
        cache.setObject(NSNumber(value: start), forKey: url as NSURL)
        return start
    }

    static func prime(_ urls: [URL]) async {
        for url in urls { _ = await videoStart(of: url) }
    }

    // MARK: which take a file is

    /// The session's takes in time order (the Watch list's order), which is how the ledger numbers them.
    static func sessionTakes(around take: URL) -> [URL] {
        EditorTakesLoader.session(around: take).filter { $0.kind == .take }.map(\.url)
    }

    /// The session's own numbers for its takes (session.json); empty for a session that never got any.
    static func takeMapping(around take: URL) -> [LiveTruthRules.TakeRef] {
        SessionMetadata.load(in: take.deletingLastPathComponent()).takes ?? []
    }

    // MARK: the maps

    /// The sources of an edit's files with the first pictures read from the files (nothing cached is trusted for an export).
    static func sources(files: [URL], takes: [URL], mapping: [LiveTruthRules.TakeRef] = []) async -> [TimeMapSource] {
        var starts: [Double] = []
        for url in files { starts.append(await videoStart(of: url)) }
        return TimeMapRules.sources(files: files, takes: takes, videoStarts: starts, mapping: mapping)
    }

    /// The map of what an export will make. `take` is the take being edited (it says which session's takes number the files).
    static func map(for recipe: ExportRecipe, take: URL) async -> TimeMap {
        let sources = await sources(files: recipe.segmentURLs, takes: sessionTakes(around: take), mapping: takeMapping(around: take))
        return TimeMapRules.make(pieces: recipe.pieces, speed: recipe.speedRanges, sources: sources)
    }

    /// The same, from what the editor holds now, for a version being saved (no waiting: first pictures come from the cache).
    static func cachedMap(timeline: EditTimeline, take: URL) -> TimeMap {
        let files = timeline.sequence.segments.map(\.url)
        let sources = TimeMapRules.sources(files: files, takes: sessionTakes(around: take), videoStarts: files.map(cachedVideoStart(of:)),
                                           mapping: takeMapping(around: take))
        return TimeMapRules.make(timeline: timeline, sources: sources)
    }
}
