//
//  SectionClipper.swift
//  Greenroom
//
//  Cuts and sends a section clip (docs/specs/sections.md SC18). AVAssetExportSession in PASSTHROUGH (no re-encode, so no quality loss and it
//  is quick) with a time range that starts at the keyframe at or before the section's start, written to a temp file, then uploaded to the
//  package's `sections/` folder with this Mac's own WorkDrive token and registered with the service through the clip routes
//  (create, progress, commit, cancel). The decisions are `SectionClipRules` (tested); this is the AV and the network.
//
import AVFoundation
import Foundation

final class SectionClipper {
    private let client: WorkDriveClient
    private let service: CarrierClient

    init(client: WorkDriveClient, service: CarrierClient) { self.client = client; self.service = service }

    /// The take's own video: sessions name their files by date, the n-th non-clip video is take n.
    static func takeVideo(in folder: URL, takeNo: Int) -> URL? {
        // Clips are cut from the recording, which may hold what a rooms edit removed.
        if RoomShareEditedOnly.videos(in: folder) != nil || RoomShareEditedOnly.hold(in: folder) != nil { return nil }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
                                                      options: [.skipsHiddenFiles]) else { return nil }
        func date(_ u: URL) -> Date {
            let v = try? u.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            return v?.creationDate ?? v?.contentModificationDate ?? .distantPast
        }
        let takes = files.filter { ["mp4", "mov", "m4v"].contains($0.pathExtension.lowercased()) && !SessionClipExporter.isClip($0) }
            .sorted { date($0) < date($1) }
        guard !takes.isEmpty else { return nil }
        return takes[min(max(0, takeNo - 1), takes.count - 1)]
    }

    /// Where the keyframe at or before `ms` is, in ms (nil: the file has no video track, or it cannot be read).
    static func keyframeMs(asset: AVAsset, at ms: Int) async -> Int? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        let t = CMTime(value: CMTimeValue(ms), timescale: 1000)
        guard let cursor = track.makeSampleCursor(presentationTimeStamp: t) else { return nil }
        var steps = 0
        while !cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue, steps < 900 {
            if cursor.stepInDecodeOrder(byCount: -1) == 0 { break }
            steps += 1
        }
        let pts = cursor.presentationTimeStamp
        guard pts.isValid, pts.seconds.isFinite else { return nil }
        return min(ms, max(0, Int((pts.seconds * 1000).rounded())))
    }

    /// Cuts `want` from its take (`from`), without re-encoding, to a temp `.mp4`. Returns the file and where it really begins.
    func cut(_ want: SectionClipRules.Want, from source: URL) async throws -> (file: URL, clipStartMs: Int, lengthMs: Int) {
        let asset = AVURLAsset(url: source)
        let key = await Self.keyframeMs(asset: asset, at: want.startMs)
        let range = SectionClipRules.range(startMs: want.startMs, endMs: want.endMs, keyframeMs: key)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw ShareProblem.other("Greenroom could not cut \u{201C}\(want.name)\u{201D} from the recording.")
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("section-\(want.sectionID)-\(UUID().uuidString.prefix(6)).mp4")
        try? FileManager.default.removeItem(at: out)
        export.outputURL = out
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        export.timeRange = CMTimeRange(start: CMTime(value: CMTimeValue(range.fromMs), timescale: 1000),
                                       end: CMTime(value: CMTimeValue(range.toMs), timescale: 1000))
        await export.export()
        guard export.status == .completed else {
            try? FileManager.default.removeItem(at: out)
            throw ShareProblem.other("Greenroom could not cut \u{201C}\(want.name)\u{201D}: \(export.error?.localizedDescription ?? "the export stopped").")
        }
        return (out, range.fromMs, range.toMs - range.fromMs)
    }

    /// The whole job: cut, tell the service, upload, commit. `progress` gets (sent, total). Cancel stops the upload and tells the service.
    func send(_ want: SectionClipRules.Want, sessionID: String, source: URL, control: TransferControl,
              progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let cut = try await cut(want, from: source)
        defer { try? FileManager.default.removeItem(at: cut.file) }
        try Task.checkCancellation()
        let size = ((try? FileManager.default.attributesOfItem(atPath: cut.file.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw ShareProblem.other("The section came out empty, so it was not sent.") }
        let start = try await service.createClip(sessionID: sessionID, body: SectionClipRules.createBody(want, size: size, lengthMs: cut.lengthMs))
        guard let folder = start.folderID else { throw ShareProblem.other("Greenroom has no folder for this section yet. Try again in a moment.") }
        let name = want.fileName
        let service = self.service
        let throttle = ProgressThrottle()
        do {
            let item = try await client.upload(fileURL: cut.file, name: name, parentID: folder, overwrite: true, control: control, progress: { sent in
                progress(sent, size)
                guard throttle.shouldSend(done: sent, total: size) else { return }
                Task.detached { try? await service.clipProgress(sessionID: sessionID, clipID: start.id, body: SectionClipRules.progressBody(doneBytes: sent, fileID: nil)) }
            })
            try await service.commitClip(sessionID: sessionID, clipID: start.id,
                                         body: SectionClipRules.commitBody(fileID: item.id, size: size, clipStartMs: cut.clipStartMs,
                                                                           lengthMs: cut.lengthMs, takeNo: want.takeNo))
            progress(size, size)
        } catch {
            if error is CancellationError || control.isCancelled {
                try? await service.cancelClip(sessionID: sessionID, clipID: start.id, body: SectionClipRules.cancelBody(fileID: nil))
                throw CancellationError()
            }
            throw error
        }
    }
}
