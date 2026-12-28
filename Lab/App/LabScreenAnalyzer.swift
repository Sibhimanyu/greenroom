//
//  LabScreenAnalyzer.swift
//
//  After a take: reads the device's `screen.mp4` once, small, and hands what was on screen every `sampleMs` (every
//  `clickSampleMs` around a click) to `LabScreenBuilder` and `LabClickWatcher`. Runs on this Mac, at low priority, one
//  picture held at a time; cancel the calling task to stop it. `LabScreenStore` keeps the result in
//  `Take N.<Device>.screens.json` (no pictures in it).
//
import AVFoundation
import CoreVideo
import Foundation

enum LabScreenAnalyzer {
    static let clickSampleMs = 66

    enum Failure: LocalizedError {
        case noPicture, unreadable(String)

        var errorDescription: String? {
            switch self {
            case .noPicture: return "There is no screen picture in this take."
            case .unreadable(let why): return "The screen recording could not be read. \(why)"
            }
        }
    }

    /// Screens, visits and unanswered clicks of one screen recording. Times in the file are ms into the take.
    static func analyze(screen: URL, pointer: LabPointerTrack?, progress: @escaping @Sendable (Double) -> Void) async throws -> LabScreenFile {
        let work = Task.detached(priority: .utility) { try await read(screen: screen, pointer: pointer, progress: progress) }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private static func read(screen: URL, pointer: LabPointerTrack?, progress: @Sendable (Double) -> Void) async throws -> LabScreenFile {
        let asset = AVURLAsset(url: screen)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noPicture }
        let (size, range, segments) = try await track.load(.naturalSize, .timeRange, .segments)
        // A first picture that comes late is an empty stretch at the start; the reader hands a picture for it anyway.
        var startMs = 0
        if let first = segments.first, first.isEmpty { startMs = Int((first.timeMapping.target.end.seconds * 1000).rounded()) }
        guard size.width > 0, size.height > 0 else { throw Failure.noPicture }
        // The screen file is at the screen's own shape, so the pointer's 0 to 1 is this picture's 0 to 1.
        let width = LabScreenRules.fineWidth
        let height = min(960, max(90, Int((Double(width) * size.height / size.width / 2).rounded()) * 2))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.unreadable("") }
        reader.add(output)
        guard reader.startReading() else { throw Failure.unreadable(reader.error?.localizedDescription ?? "") }
        defer { reader.cancelReading() }

        let clicks = (pointer?.clicks ?? []).map(\.t).sorted()
        var builder = LabScreenBuilder()
        var watcher = LabClickWatcher(pointer: pointer ?? LabPointerTrack())
        let endMs = max(0, Int((range.end.seconds * 1000).rounded()))

        /// The picture on screen now, and the next moment one is wanted.
        var held: (buffer: CVPixelBuffer, ms: Int)?
        var grid: LabLumaGrid?
        var tick = 0
        var nextScreen = 0
        var reported = 0.0
        var count = 0

        func look(until ms: Int) {
            guard let now = held else { return }
            while tick < ms {
                if grid == nil { grid = luma(of: now.buffer) }
                guard let grid else { break }
                let near = LabClickWatcher.isNearClick(tick, clicks: clicks)
                if near { watcher.add(grid, atMs: tick) }
                if tick >= nextScreen {
                    builder.add(grid, atMs: tick)
                    nextScreen = tick + LabScreenRules.sampleMs
                }
                tick = near || LabClickWatcher.isNearClick(tick + LabScreenRules.sampleMs, clicks: clicks)
                    ? tick + clickSampleMs : nextScreen
            }
        }

        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard seconds.isFinite else { continue }
            let ms = max(0, Int((seconds * 1000).rounded()))
            // Within a millisecond of the empty stretch's end is the first real picture.
            if ms < startMs - 1 { continue }
            if held == nil { tick = ms; nextScreen = ms } else { look(until: ms) }
            held = (buffer, ms)
            grid = nil
            count += 1
            if count % 60 == 0 {
                let done = endMs > 0 ? min(0.99, Double(ms) / Double(endMs)) : 0
                if done - reported >= 0.01 { reported = done; progress(done) }
                await Task.yield()
            }
        }
        try Task.checkCancellation()
        if reader.status == .failed { throw Failure.unreadable(reader.error?.localizedDescription ?? "") }
        guard let last = held else { throw Failure.noPicture }
        look(until: max(endMs, last.ms + 1))
        let end = max(endMs, last.ms)
        let found = builder.finish(endMs: end)
        progress(1)
        return LabScreenFile(screens: found.screens, visits: found.visits, unansweredClicks: watcher.finish())
    }

    private static func luma(of buffer: CVPixelBuffer) -> LabLumaGrid? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { out in
            for y in 0..<height {
                memcpy(out.baseAddress! + y * width, base + y * stride, width)
            }
        }
        return LabLumaGrid(width: width, height: height, pixels: pixels)
    }
}

/// `Take N.<Device>.screens.json`.
enum LabScreenStore {
    /// Nil when there is none, it does not read, or it was written by another version.
    static func load(device folderName: String, for take: URL) -> LabScreenFile? {
        guard let data = try? Data(contentsOf: LabTakeFiles.screensURL(device: folderName, for: take)),
              let file = try? JSONDecoder().decode(LabScreenFile.self, from: data),
              file.version == LabScreenFile.currentVersion else { return nil }
        return file
    }

    @discardableResult
    static func save(_ file: LabScreenFile, device folderName: String, for take: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(file) else { return false }
        return (try? data.write(to: LabTakeFiles.screensURL(device: folderName, for: take), options: .atomic)) != nil
    }
}
