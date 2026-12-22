//
//  LayerRebuild.swift
//  Greenroom
//
//  A crashed take's `layers.json`, rebuilt from the live lines and what the files show (crash-safe-recording R6,
//  studio-recording R148.7). The deciding is `LayerRecovery`; this reads the disk. Apart from `CrashRecovery`, which
//  runs it, so the tests run the same code on a real crashed take.
//

import AVFoundation
import Foundation

enum LayerRebuild {
    /// The seconds AVFoundation can play from a file, nil when it cannot be read.
    static func readableSeconds(_ url: URL) async -> Double? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.isNumeric else { return nil }
        let seconds = duration.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    static func run(take: URL, seconds: Double?, folder: URL, log: (String) -> Void) async {
        let lines = LayerStore.readLines(folder.appendingPathComponent(LayerStore.liveName))
        var files: [LayerFileFact] = []
        for name in [LayerStore.screenName, LayerStore.cameraAlphaName, LayerStore.cameraName, LayerStore.maskName,
                     LayerStore.camera2AlphaName, LayerStore.camera2Name, LayerStore.mask2Name]
        where FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
            files.append(LayerFileFact(name: name, seconds: await readableSeconds(folder.appendingPathComponent(name))))
        }
        // R148.7: a meeting take's people and share, whatever the live file says about them.
        let others = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            .filter { LayerRecovery.personID(file: $0) != nil || $0 == MeetingLayerEvents.shareFile }
        for name in others {
            let url = folder.appendingPathComponent(name)
            var size: LayerSize?
            if let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
               let natural = try? await track.load(.naturalSize) { size = LayerSize(natural) }
            files.append(LayerFileFact(name: name, seconds: await readableSeconds(url), size: size))
        }
        // A take from before the live file had a header: the screen file knows the canvas.
        var canvas: LayerSize?, rate: Int?
        if LayerRecovery.split(lines).canvas == nil {
            let probe = files.first { $0.name != LayerStore.maskName && $0.name != LayerStore.mask2Name && $0.seconds != nil
                && LayerRecovery.personID(file: $0.name) == nil && $0.name != MeetingLayerEvents.shareFile }
            if let probe, let track = try? await AVURLAsset(url: folder.appendingPathComponent(probe.name)).loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize), let fps = try? await track.load(.nominalFrameRate) {
                canvas = LayerSize(size)
                rate = fps > 0 ? Int(fps.rounded()) : nil
            }
        }
        guard let doc = LayerRecovery.document(take: take.lastPathComponent, lines: lines, files: files,
                                               fallbackCanvas: canvas, fallbackFrameRate: rate,
                                               takeSeconds: seconds) else {
            log("The layers' layout of \(take.lastPathComponent) could not be rebuilt; its live file is kept.")
            return
        }
        // `writeFinal` removes `layers.jsonl` only once `layers.json` is written.
        if !LayerStore.writeFinal(doc, in: folder) { log("The layers' layout file could not be saved; the live file is kept.") }
    }
}
