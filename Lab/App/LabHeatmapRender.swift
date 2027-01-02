//
//  LabHeatmapRender.swift
//
//  Draws a heatmap (docs/specs/lab.md R43): the first frame of the range from the device's `screen.mp4` (AVAssetImageGenerator),
//  the grid from `LabHeatmapRules` blown up over it with the ramp in `LabHeatmapRules.color`, and, for the click map, a small dot
//  at every click. An exported picture also carries a caption line, and for gaze the word "Experimental". Needs CoreGraphics and
//  AppKit text; the numbers are in the rules file.
//
import AVFoundation
import AppKit
import Foundation

enum LabHeatmapRender {
    /// The grid as a small RGBA picture (one pixel a cell), premultiplied.
    /// One colour, stronger where there is more: the live map, where several kinds lie over each other.
    static func heatImage(_ grid: LabHeatGrid, tint: LabHeatTint) -> CGImage? {
        image(grid) { v in (tint.red, tint.green, tint.blue, min(1, v * 1.6) * 0.75) }
    }

    static func heatImage(_ grid: LabHeatGrid) -> CGImage? {
        image(grid) { let c = LabHeatmapRules.color($0); return (c.r, c.g, c.b, c.a) }
    }

    private static func image(_ grid: LabHeatGrid, _ colour: (Double) -> (Double, Double, Double, Double)) -> CGImage? {
        guard grid.columns > 0, grid.rows > 0, grid.values.count == grid.columns * grid.rows else { return nil }
        var bytes = [UInt8](repeating: 0, count: grid.values.count * 4)
        for (i, v) in grid.values.enumerated() {
            let (r, g, b, a) = colour(Double(v))
            bytes[i * 4] = UInt8((r * a * 255).rounded())
            bytes[i * 4 + 1] = UInt8((g * a * 255).rounded())
            bytes[i * 4 + 2] = UInt8((b * a * 255).rounded())
            bytes[i * 4 + 3] = UInt8((a * 255).rounded())
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: grid.columns, height: grid.rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: grid.columns * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The still with the heat over it. With no still, a dark plate of the screen's shape. `caption` (exports) goes on a band along
    /// the bottom. Top-left origin in `clicks` (0 to 1).
    /// `tinted`: several maps, each in its own colour, instead of `grid`.
    static func compose(still: CGImage?, grid: LabHeatGrid, clicks: [CGPoint], aspect: Double, caption: String?,
                        tinted: [(LabHeatGrid, LabHeatTint)] = []) -> CGImage? {
        let width = still?.width ?? 1920
        let height = still?.height ?? max(1, Int((1920 / max(aspect, 0.2)).rounded()))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if let still { ctx.draw(still, in: rect) } else { ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.12, blue: 0.16, alpha: 1)); ctx.fill(rect) }
        // A veil so a bright screen does not wash the heat out.
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28)); ctx.fill(rect)
        ctx.interpolationQuality = .high
        if tinted.isEmpty, let heat = heatImage(LabHeatmapRules.upsample(grid, by: 6)) { ctx.draw(heat, in: rect) }
        for (one, tint) in tinted { if let heat = heatImage(LabHeatmapRules.upsample(one, by: 6), tint: tint) { ctx.draw(heat, in: rect) } }
        // CGContext's origin is bottom-left; clicks are top-left.
        let radius = max(4, CGFloat(width) * 0.0055)
        for p in clicks {
            let c = CGPoint(x: p.x * CGFloat(width), y: (1 - p.y) * CGFloat(height))
            let dot = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95)); ctx.fillEllipse(in: dot)
            ctx.setStrokeColor(CGColor(srgbRed: 0.063, green: 0.094, blue: 0.157, alpha: 1)); ctx.setLineWidth(max(1.5, radius * 0.3)); ctx.strokeEllipse(in: dot)
        }
        if let caption { drawCaption(caption, in: ctx, width: width, height: height) }
        return ctx.makeImage()
    }

    private static func drawCaption(_ text: String, in ctx: CGContext, width: Int, height: Int) {
        let size = max(14, CGFloat(width) * 0.012)
        let band = CGRect(x: 0, y: 0, width: CGFloat(width), height: size * 2.4)
        ctx.setFillColor(CGColor(srgbRed: 0.063, green: 0.094, blue: 0.157, alpha: 0.88)); ctx.fill(band)
        let attributed = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor.white])
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        attributed.draw(at: CGPoint(x: size, y: size * 0.7))
        NSGraphicsContext.restoreGraphicsState()
    }

    static func png(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// The frame of `url` at `ms` (the nearest frame; nil when the file does not read).
    static func still(of url: URL, atMs ms: Int, maxWidth: CGFloat? = nil) async -> CGImage? {
        await still(of: AVURLAsset(url: url), atMs: ms, maxWidth: maxWidth)
    }

    static func still(of asset: AVAsset, atMs ms: Int, maxWidth: CGFloat? = nil) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if let maxWidth { generator.maximumSize = CGSize(width: maxWidth, height: maxWidth) }
        generator.requestedTimeToleranceBefore = CMTime(value: 500, timescale: 1000)
        generator.requestedTimeToleranceAfter = CMTime(value: 500, timescale: 1000)
        return try? await generator.image(at: CMTime(value: Int64(max(0, ms)), timescale: 1000)).image
    }
}

/// What a device's files say about where things were, loaded once per device.
struct LabHeatmapData {
    var pointer: LabPointerTrack?
    var gaze: LabGazeRules.File?
    /// The still under the map is read when asked for.
    var screenFile: URL?
    var aspect: Double
    var totalMs: Int

    static func load(take: URL, device folderName: String, screenFile: URL?, aspect: Double, totalMs: Int) -> LabHeatmapData {
        var pointer = LabPointerStore.load(device: folderName, for: take)
        if pointer == nil || pointer?.clicks.isEmpty == true {
            // A take from before pointer.json: the clicks are still in events.json (no button there).
            if let data = try? Data(contentsOf: LabTakeFiles.eventsURL(device: folderName, for: take)),
               let events = try? JSONDecoder().decode(RecordingEvents.self, from: data), !events.clicks.isEmpty {
                var p = pointer ?? LabPointerTrack()
                p.clicks = events.clicks.map { LabPointerClick(t: Int(($0.t * 1000).rounded()), x: $0.x, y: $0.y, button: "left") }
                pointer = p
            }
        }
        let gaze = (try? Data(contentsOf: LabTakeFiles.gazeURL(device: folderName, for: take)))
            .flatMap { try? JSONDecoder().decode(LabGazeRules.File.self, from: $0) }
        return LabHeatmapData(pointer: pointer, gaze: gaze, screenFile: screenFile, aspect: aspect, totalMs: totalMs)
    }

    /// The same, in time order and in one-second buckets, for the map that follows the playhead.
    func timeline(_ mode: LabHeatmapMode) -> LabHeatTimeline {
        switch mode {
        case .off: return LabHeatTimeline()
        case .clicks: return LabHeatTimeline(LabHeatTimeline.clicks(pointer?.clicks ?? []))
        case .pointer:
            let t = pointer ?? LabPointerTrack()
            return LabHeatTimeline(LabHeatTimeline.held(t.t.indices.map { .init(t: t.t[$0], x: t.x[$0], y: t.y[$0]) }))
        case .gaze: return LabHeatTimeline(LabHeatTimeline.held(gaze.map(LabGazeRules.samples) ?? []))
        }
    }

    /// The points a mode draws.
    func points(_ mode: LabHeatmapMode) -> [LabHeatPoint] {
        switch mode {
        case .off: return []
        case .clicks: return LabHeatmapRules.clickPoints(pointer?.clicks ?? [])
        case .pointer: return pointer.map { LabHeatmapRules.pointerPoints($0) } ?? []
        case .gaze: return gaze.map { LabHeatmapRules.dwellPoints(LabGazeRules.samples($0)) } ?? []
        }
    }

    func has(_ mode: LabHeatmapMode) -> Bool { !points(mode).isEmpty }

    /// When the first thing of this map happened.
    func firstMs(_ mode: LabHeatmapMode) -> Int? {
        switch mode {
        case .off: return nil
        case .clicks: return pointer?.clicks.map(\.t).min()
        case .pointer: return pointer?.t.min()
        case .gaze: return gaze?.t.min()
        }
    }

    /// The maps over a still of the screen at `stillMs`, with its caption, for a file.
    func exportImage(layers: [(mode: LabHeatmapMode, points: [LabHeatPoint])], clicks: [LabHeatPoint], stillMs: Int, take: String, device: String,
                     place: String? = nil, asset: AVAsset? = nil) async -> CGImage? {
        let grids = layers.map { (mode: $0.mode, grid: LabHeatmapRules.grid(points: $0.points, aspect: aspect, sigma: LabHeatmapRules.sigma($0.mode))) }
        guard let first = grids.first else { return nil }
        let still: CGImage?
        if let screenFile { still = await LabHeatmapRender.still(of: asset ?? AVURLAsset(url: screenFile), atMs: stillMs) } else { still = nil }
        return LabHeatmapRender.compose(still: still, grid: first.grid, clicks: clicks.map { CGPoint(x: $0.x, y: $0.y) }, aspect: aspect,
                                        caption: LabHeatmapRules.caption(take: take, device: device, modes: layers.map(\.mode), place: place),
                                        tinted: grids.count > 1 ? grids.map { ($0.grid, LabHeatShow.tint($0.mode)) } : [])
    }
}
