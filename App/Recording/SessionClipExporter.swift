//
//  SessionClipExporter.swift
//  Greenroom
//
//  Cuts a marked range out of a finished recording. The picture comes from `FinishedVideo` (chat and reactions drawn in when
//  the stretch has any, R63.6).
//
//  Passthrough, not re-encode: the bytes are copied straight across, so a
//  five-minute clip of a class costs a few seconds and loses nothing. The price
//  is that the cut lands on a keyframe rather than an exact frame, so a clip can
//  begin up to one keyframe interval early - a second or two at the recorder's
//  settings. Early is the right direction to be wrong in: the moment the teacher
//  marked is always inside the clip, with a little run-up.
//
//  Re-encoding would be frame-exact and would also spend minutes of CPU per clip
//  and throw away quality, to fix a second of run-up nobody asked to remove.
//
import AVFoundation
import Foundation

enum SessionClipExporter {

    enum Failure: LocalizedError {
        case unreadable(URL)
        case noExportSession
        case rangeOutsideRecording
        case exportFailed(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let url):
                return "Couldn't read \(url.lastPathComponent). The recording may still be finishing, or it may be damaged."
            case .noExportSession:
                return "This Mac couldn't open an export session for that recording."
            case .rangeOutsideRecording:
                return "That clip falls outside the recording. It may have been marked against a different take."
            case .exportFailed(let reason):
                return reason
            }
        }
    }

    /// What actually came out, which is not always what was asked for.
    struct Export {
        let url: URL
        let requested: SessionClip
        let actualDuration: Double
        /// How much run-up the keyframe cut added, in seconds. Reported rather
        /// than hidden: a clip labelled "5 min" that is 5:02 long should be able
        /// to say why.
        var addedLeadIn: Double { max(0, actualDuration - Double(requested.durationMs) / 1000) }
    }

    /// Clips live in the session folder, directly beside the recording.
    ///
    /// They used to sit in a clips/ subfolder. That was protecting the scanner
    /// from having to tell a clip apart from a recording, which is the wrong
    /// thing to optimise for: the folder is named after the class, so what a
    /// teacher expects to find inside it is that class's clips, not another
    /// folder. The `Clip ` prefix below does the telling-apart instead, and it
    /// does it in Finder too, where no scanner is involved.
    static func clipsFolder(for recording: URL) -> URL {
        recording.deletingLastPathComponent()
    }

    /// Marks a file as a clip rather than a recording, in the one place both
    /// the app and Finder can see it.
    static let clipPrefix = "Clip "

    static func isClip(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix(clipPrefix)
    }

    /// Named by the time of day it was marked and how long it is, because that
    /// is how a teacher remembers a moment: "the bit around twenty past".
    ///
    /// No index in the name, deliberately. An index would renumber if an earlier
    /// clip were deleted, so the file would stop matching whatever anybody had
    /// already written down or shared.
    static func exportURL(for clip: SessionClip, from recording: URL) -> URL {
        clipsFolder(for: recording).appendingPathComponent(clipFileName(for: clip))
    }

    static func clipFileName(for clip: SessionClip) -> String {
        "\(clipPrefix)\(clip.markedAtLabel) (\(clip.durationLabel)).mp4"
    }

    static func isExported(_ clip: SessionClip, from recording: URL) -> Bool {
        FileManager.default.fileExists(atPath: exportURL(for: clip, from: recording).path)
    }

    /// Cuts one clip. Returns immediately if it already exists on disk.
    @discardableResult
    static func export(_ clip: SessionClip, from recording: URL,
                       to explicitOutput: URL? = nil) async throws -> Export {
        try await export(clip, of: FinishedVideo.of(recording), to: explicitOutput ?? exportURL(for: clip, from: recording))
    }

    /// The cut itself, for any file `FinishedVideo` describes: a take, or a clip-buffer replay.
    private static func export(_ clip: SessionClip, of finished: FinishedVideo, to output: URL) async throws -> Export {
        let recording = finished.file
        let asset = AVURLAsset(url: recording)

        guard let total = try? await asset.load(.duration), total.isValid, total.seconds > 0 else {
            throw Failure.unreadable(recording)
        }
        // A mark can outlive the file it belongs to - a recording deleted and
        // replaced, a sidecar adopted onto the wrong take. Clamp rather than
        // hand AVFoundation a range it will fail on obscurely.
        let start = max(0, min(clip.startSeconds, total.seconds))
        let end = max(start, min(clip.endSeconds, total.seconds))
        guard end - start > 0.1 else { throw Failure.rangeOutsideRecording }

        try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)

        // R63.6: `FinishedVideo` decides. A stretch with chat or reactions in it is drawn (and so re-encoded); a take with them
        // already in it, or with nothing showing there, is still cut without touching the picture.
        let produced: Double
        do {
            produced = try await finished.cut(range: start...end, to: output)
        } catch let failure as FinishedVideo.Failure {
            switch failure {
            case .noExportSession: throw Failure.noExportSession
            case .noVideoTrack, .nothingToExport: throw Failure.rangeOutsideRecording
            case .exportFailed(let reason): throw Failure.exportFailed(reason)
            }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw Failure.exportFailed(error.localizedDescription)
        }
        return Export(url: output, requested: clip, actualDuration: produced)
    }

    /// Cuts the last `minutes` out of `source`, into its own clips/ folder.
    ///
    /// The clip-buffer path. The recorder hands back a file holding the whole ring, so
    /// "the last two minutes" means the tail of a five-minute file rather than a
    /// range measured from the start of a class.
    ///
    /// Consumes `source`: a replay save is a temporary artifact, and leaving it
    /// beside the clip would double the disk cost of every clip taken.
    @discardableResult
    /// - Parameter destination: where the clip belongs, which is NOT always
    ///   beside the source. A buffer save lands in the folder the recorder
    ///   was given, and that used to be the recordings root until a recording
    ///   started - so a clip taken without recording was ending up in a clips/
    ///   folder at the root instead of in the session it came from, where
    ///   nothing was looking for it.
    static func exportTail(minutes: Int, of source: URL, markedAt: Date,
                           into destination: URL? = nil) async throws -> Export {
        let asset = AVURLAsset(url: source)
        guard let total = try? await asset.load(.duration), total.isValid, total.seconds > 0 else {
            throw Failure.unreadable(source)
        }
        let seconds = total.seconds
        let wanted = min(Double(minutes) * 60, seconds)
        let clip = SessionClip(startMs: Int((seconds - wanted) * 1000),
                               endMs: Int(seconds * 1000),
                               markedAt: markedAt)

        let folder = destination ?? clipsFolder(for: source)
        let output = folder.appendingPathComponent(clipFileName(for: clip))
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: output)

        // A replay of a take that was rolling carries that take's chat and reactions (`FinishedVideo.noteReplay`).
        defer { FinishedVideo.forgetReplay(source) }
        let finished = FinishedVideo.replay(source)

        // The ring already IS what was asked for. Copying a few hundred MB to
        // achieve a rename would be silly (unless chat or reactions have to be drawn into it).
        if wanted >= seconds - 1.0, finished.plan(fileDuration: seconds) == .asRecorded {
            try FileManager.default.moveItem(at: source, to: output)
            return Export(url: output, requested: clip, actualDuration: seconds)
        }

        let export = try await export(clip, of: finished, to: output)
        try? FileManager.default.removeItem(at: source)
        return export
    }

    /// Exports every clip that is not already on disk, newest mark last so the
    /// folder fills in the order the class happened.
    ///
    /// Returns what succeeded and what did not, rather than throwing on the
    /// first failure: one unreadable clip should not stop the other four.
    static func exportAll(_ clips: [SessionClip],
                          from recording: URL,
                          onProgress: (@MainActor (Int, Int) -> Void)? = nil)
    async -> (exported: [Export], failed: [(SessionClip, Error)]) {
        var exported: [Export] = []
        var failed: [(SessionClip, Error)] = []
        let ordered = clips.sorted { $0.startMs < $1.startMs }
        for (index, clip) in ordered.enumerated() {
            if let report = onProgress { await report(index, ordered.count) }
            do { exported.append(try await export(clip, from: recording)) }
            catch { failed.append((clip, error)) }
        }
        if let report = onProgress { await report(ordered.count, ordered.count) }
        return (exported, failed)
    }
}
