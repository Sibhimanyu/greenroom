//
//  TakeLayerManifest.swift
//  Greenroom
//
//  Media layers of a take (docs/specs/studio-recording.md R64.1, R64.4, R64.5): which layer files a take has,
//  how big they are, where they start, and what could not be saved. Pure (Foundation and CoreGraphics only;
//  the tests compile this file as it is).
//
//  The manifest is read out of `layers.json` (`LayerDocument`), which now also holds a `camera2` track. A take
//  from before has no `camera2` and maybe no document at all; both read as "the layers it has", never as
//  broken (R64.5). A later phase (R64.3, composing from layers) reads `entries`: file, maskFile, size,
//  startOffset and status of each kind.
//

import CoreGraphics
import Foundation

enum TakeLayerKind: String, Codable, CaseIterable, Equatable {
    case screen, camera1, camera2

    /// For the one calm line on the session page.
    var title: String {
        switch self {
        case .screen: return "the screen"
        case .camera1: return "Camera 1"
        case .camera2: return "Camera 2"
        }
    }
}

enum TakeLayerStatus: String, Codable, Equatable {
    case ok
    /// The layer stopped before the take did (low disk): its file is whole but not long enough to compose from.
    case short
    /// The writer failed (disk, encoder); `reason` says why.
    case failed
    /// Nothing was written (it was never needed, or never had a picture).
    case off
    /// The document says it is fine but its file is not on disk.
    case missing
}

struct TakeLayerEntry: Equatable {
    var kind: TakeLayerKind
    var file: String
    /// The fallback's second file (the person mask as a movie), when the take used it.
    var maskFile: String?
    var size: LayerSize?
    /// Seconds from the take's first frame to this file's first frame. Layer files start at the MP4's first frame,
    /// so this is 0 today; a reader must still add it.
    var startOffset: Double
    var status: TakeLayerStatus
    var reason: String?
    /// True when the file carries the person's mask (in its alpha, or in `maskFile`).
    var hasMask: Bool
}

enum TakeLayerRules {
    static let manifestVersion = 2

    /// R64.1: the layers a combination needs: the screen when something is shared, Camera 1 when a camera is on,
    /// Camera 2 when two cameras are used.
    static func needed(sharing: Bool, camera1On: Bool, camera2Used: Bool) -> [TakeLayerKind] {
        var kinds: [TakeLayerKind] = []
        if sharing { kinds.append(.screen) }
        if camera1On { kinds.append(.camera1) }
        if camera2Used && camera1On { kinds.append(.camera2) }
        return kinds
    }

    // MARK: The screen at its own shape (R64.1)

    /// The longest side of a screen file. A screen is kept at its own shape, never fitted to 16:9, but a 5K
    /// display is not encoded at 5K.
    static let screenLongEdge: CGFloat = 2560

    /// The screen file's size: the source's shape, the long side at most `screenLongEdge`, both sides even.
    static func screenFileSize(source: CGSize) -> CGSize {
        guard source.width >= 1, source.height >= 1 else { return CGSize(width: 1920, height: 1080) }
        let scale = min(1, screenLongEdge / max(source.width, source.height))
        func even(_ v: CGFloat) -> CGFloat { max(2, (v * scale / 2).rounded() * 2) }
        return CGSize(width: even(source.width), height: even(source.height))
    }

    /// Where a picture of `source`'s shape sits in a file of `size`: the whole file when the shape is the same
    /// (a window that was resized during the take is the only reason it is not), else aspect-fitted and centred.
    static func fit(source: CGSize, into size: CGSize) -> CGRect {
        guard source.width >= 1, source.height >= 1 else { return CGRect(origin: .zero, size: size) }
        let scale = min(size.width / source.width, size.height / source.height)
        let w = source.width * scale, h = source.height * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    // MARK: Failure and the session page (R64.4)

    /// One calm line for the session page when some layer could not be saved; nil when nothing is wrong.
    static func cannotEditLine(_ manifest: TakeLayerManifest) -> String? {
        let bad = manifest.entries.filter { $0.status == .failed || $0.status == .missing }
        guard !bad.isEmpty else {
            return manifest.entries.contains { $0.status == .short }
                ? "The editing layers stop part way through this take. The recording itself is complete." : nil
        }
        let names = bad.map { $0.kind.title }
        let list = names.count == 1 ? names[0]
            : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        let first = list.prefix(1).uppercased() + list.dropFirst()
        return "\(first) could not be saved for editing. The recording itself is complete."
    }

    // MARK: Cost (R64.4)

    /// Megabytes of layer files per minute of take; nil for a take with no length.
    static func megabytesPerMinute(bytes: Int64, seconds: Double) -> Double? {
        guard seconds > 0 else { return nil }
        return Double(bytes) / 1_000_000 / (seconds / 60)
    }

    static func costLine(bytes: Int64, seconds: Double) -> String? {
        guard let mbMin = megabytesPerMinute(bytes: bytes, seconds: seconds) else { return nil }
        return "Layers took \(String(format: "%.0f", mbMin)) MB a minute (about \(String(format: "%.1f", mbMin * 60 / 1000)) GB an hour)."
    }
}

/// R148: one other person's file, or (no id) the file of the screen someone else shared. Apart from `TakeLayerEntry`
/// on purpose: a `TakeLayerKind` is one of the owner's own layers, and whether one of these being short or gone matters
/// depends on whether the person was on air (R148.8).
struct MeetingLayerEntry: Equatable {
    /// Zoom's id; nil for the share.
    var userID: UInt32?
    /// Empty for the share.
    var name: String
    var file: String
    var size: LayerSize?
    var startOffset: Double
    var status: TakeLayerStatus
    var reason: String?
}

struct TakeLayerManifest: Equatable {
    var version = TakeLayerRules.manifestVersion
    var entries: [TakeLayerEntry] = []
    /// R148: a meeting take's other people, in the order their files were made, and the shared screen.
    var people: [MeetingLayerEntry] = []
    var share: MeetingLayerEntry?

    func entry(_ kind: TakeLayerKind) -> TakeLayerEntry? { entries.first { $0.kind == kind } }

    /// What a take has. `document` is its `layers.json` (nil: none, as every take before layers); `fileExists`
    /// says whether a file named in it is on disk. A document from before Camera 2 simply has no camera2 entry.
    init(document: LayerDocument?, fileExists: (String) -> Bool) {
        guard let document else { return }
        func meeting(_ track: LayerTrackInfo, userID: UInt32?, name: String) -> MeetingLayerEntry {
            var status = TakeLayerStatus(rawValue: track.status) ?? .failed
            if status == .ok || status == .short, !fileExists(track.file) { status = .missing }
            return MeetingLayerEntry(userID: userID, name: name, file: track.file, size: track.size,
                                     startOffset: track.startOffset ?? 0, status: status, reason: track.reason)
        }
        people = (document.tracks.people ?? []).map { meeting($0.info, userID: $0.id, name: $0.name) }
        share = document.tracks.share.map { meeting($0, userID: nil, name: "") }
        func entry(_ kind: TakeLayerKind, _ track: LayerTrackInfo?, hasMask: Bool) -> TakeLayerEntry? {
            guard let track else { return nil }
            var status = TakeLayerStatus(rawValue: track.status) ?? .failed
            if status == .ok || status == .short, !fileExists(track.file) || (track.maskFile.map { !fileExists($0) } ?? false) { status = .missing }
            return TakeLayerEntry(kind: kind, file: track.file, maskFile: track.maskFile, size: track.size,
                                  startOffset: track.startOffset ?? 0, status: status, reason: track.reason,
                                  hasMask: hasMask && (track.alpha == true || track.maskFile != nil))
        }
        entries = [entry(.screen, document.tracks.screen, hasMask: false),
                   entry(.camera1, document.tracks.camera, hasMask: true),
                   entry(.camera2, document.tracks.camera2, hasMask: true)].compactMap { $0 }
    }
}
