//
//  RoomSessionsSendPart.swift
//  Greenroom Rooms
//
//  One part of a video becomes a recording of its own, in its own folder, so it has a list row and a link of its own.
//  The file it is cut from is only read. Test-compiled; the cutting itself is passed in by the tests.
//

import AVFoundation
import Foundation

enum RoomSendPart {
    enum Failure: Error { case nothingToCut, couldNotCut }

    /// Parts being cut now: Quit would lose them.
    @MainActor private(set) static var beingCut = 0

    @MainActor static func counted<T: Sendable>(_ work: () async throws -> T) async rethrows -> T {
        beingCut += 1
        defer { beingCut -= 1 }
        return try await work()
    }

    /// A part cut for the editor opens Send only while that editor is still up.
    static func arrived(from recording: URL?, editing: String?, open: () -> Void, say: (String) -> Void) {
        if let recording, editing != recording.path { return say("The part is saved in Recordings.") }
        open()
    }

    typealias Cut = (_ source: URL, _ target: URL, _ range: ClosedRange<Double>) async throws -> Void

    /// The new recording's file. A failure leaves no folder behind.
    /// `removingSource`: the source is a temporary video made for this, and goes on every way out.
    static func make(from source: URL, range: ClosedRange<Double>, name: String, in directory: URL, now: Date = Date(),
                     removingSource: Bool = false, cut: Cut = RoomSendPart.export) async throws -> URL {
        defer { if removingSource { try? FileManager.default.removeItem(at: source) } }
        guard range.lowerBound >= 0, range.upperBound - range.lowerBound >= 0.5 else { throw Failure.nothingToCut }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderName = SessionFolders.sessionFolderName(className: title, started: now, fallback: "Part")
        let folder = SessionFolders.uniqueSessionFolder(named: folderName, in: directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let target = folder.appendingPathComponent(stamp.string(from: now) + ".mp4")
        // Cut under a hidden name: half a video is not listed, so it cannot be sent or deleted.
        let draft = folder.appendingPathComponent("." + target.deletingPathExtension().lastPathComponent + ".cutting.mp4")
        do {
            // The editor's render is already the part: moved, not encoded a second time.
            if removingSource, range.lowerBound < 0.05,
               let length = try? await AVURLAsset(url: source).load(.duration).seconds, range.upperBound >= length - 0.5 {
                try FileManager.default.moveItem(at: source, to: draft)
            } else {
                try await cut(source, draft, range)
            }
            try FileManager.default.moveItem(at: draft, to: target)
        } catch {
            // Only what this call made.
            try? FileManager.default.removeItem(at: draft)
            if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                try? FileManager.default.removeItem(at: folder)
            }
            throw error
        }
        var metadata = SessionMetadata.load(in: folder)
        metadata.title = title.isEmpty ? nil : title
        metadata.kind = SessionMetadata.Kind.recording.rawValue
        metadata.save(in: folder)
        return target
    }

    /// Encoded again, so it starts and ends where asked rather than at the nearest key frame.
    static func export(_ source: URL, _ target: URL, _ range: ClosedRange<Double>) async throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw Failure.couldNotCut
        }
        session.outputURL = target
        session.outputFileType = .mp4
        session.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                                        end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
        await session.export()
        guard session.status == .completed else { throw session.error ?? Failure.couldNotCut }
    }
}
