//
//  LabWebStitcher.swift
//
//  Website tests (docs/specs/lab.md R52): a picture of the whole page a tester saw, put together on this Mac from the
//  screen recording and the log's `view` events. Only pictures taken while nothing moved; the log's clock is measured
//  against the video first; bars that stay on screen are drawn once; what nobody scrolled to stays clear; form fields
//  are covered before anything is drawn. Two passes over the file, one picture of it held at a time, the page at most
//  `maxPixels`; low priority, cancel the calling task to stop it.
//
import Accelerate
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation

struct LabWebPagePicture {
    /// The page from its top left; clear where nothing was seen.
    var image: CGImage
    /// Picture pixels for one CSS pixel of the page.
    var scale: Double
    var unseenShare: Double
    /// Stretches of the page never seen, in CSS pixels down it.
    var unseen: [ClosedRange<Double>]
    /// Share of the picture drawn before the page last changed height, and not seen since.
    var staleShare: Double
    /// Video time = log time + this.
    var offsetMs: Int
    /// Scrolls found in both log and video. 0: the offset could not be measured and is taken as 0.
    var offsetMatches: Int
    var picturesUsed: Int
    var picturesMoved: Int
    var picturesDropped: Int
    var coveredFields: Int
    var unplacedFields: [String]
    var notes: [String]
}

enum LabWebStitcher {
    static let maxPixels = 40_000_000
    /// The smaller copy the clock is measured on.
    private static let watchWidth = 480
    private static let coverGrey: UInt8 = 208

    enum Failure: LocalizedError {
        case noPicture, nothingToShow, unreadable(String)

        var errorDescription: String? {
            switch self {
            case .noPicture: return "There is no screen picture in this take."
            case .nothingToShow: return "No picture of this page can be made: it was never still and in front with a known layout."
            case .unreadable(let why): return "The screen recording could not be read. \(why)"
            }
        }
    }

    /// `visits`: one tester's visits of one page (`LabWebPages`). Those at the window width used most are drawn.
    static func picture(screen: URL, take: LabWebTake, visits: [String], maxPixels: Int = maxPixels,
                        progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> LabWebPagePicture {
        let work = Task.detached(priority: .utility) {
            try await make(screen: screen, plan: LabWebStitchRules.plan(LabWebTimeline.make(take), visits: visits),
                           maxPixels: maxPixels, progress: progress)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    // MARK: Reading

    private struct Video {
        var asset: AVURLAsset
        var track: AVAssetTrack
        var width: Int
        var height: Int
        var startMs: Int
        var frameMs: Double
    }

    private static func open(_ url: URL) async throws -> Video {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noPicture }
        let (size, segments, rate) = try await track.load(.naturalSize, .segments, .nominalFrameRate)
        guard size.width > 0, size.height > 0 else { throw Failure.noPicture }
        var startMs = 0
        if let first = segments.first, first.isEmpty { startMs = Int((first.timeMapping.target.end.seconds * 1000).rounded()) }
        return Video(asset: asset, track: track, width: Int(size.width), height: Int(size.height), startMs: startMs,
                     frameMs: rate > 1 ? 1000 / Double(rate) : 1000 / 30)
    }

    /// Every picture between two times, in order.
    private static func read(_ video: Video, from: Int, to: Int, width: Int, height: Int, format: OSType,
                             each: (CVPixelBuffer, Int) throws -> Bool) async throws {
        let reader = try AVAssetReader(asset: video.asset)
        let output = AVAssetReaderTrackOutput(track: video.track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.unreadable("") }
        reader.add(output)
        let start = CMTime(value: CMTimeValue(max(0, from)), timescale: 1000)
        reader.timeRange = CMTimeRange(start: start, end: CMTime(value: CMTimeValue(max(from + 1, to)), timescale: 1000))
        guard reader.startReading() else { throw Failure.unreadable(reader.error?.localizedDescription ?? "") }
        defer { reader.cancelReading() }
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard seconds.isFinite else { continue }
            let ms = Int((seconds * 1000).rounded())
            if ms < video.startMs - 1 { continue }
            if try !each(buffer, ms) { break }
            count += 1
            if count % 30 == 0 { await Task.yield() }
        }
        try Task.checkCancellation()
        if reader.status == .failed { throw Failure.unreadable(reader.error?.localizedDescription ?? "") }
    }

    // MARK: The clock

    /// When the page's place on screen began to change, after having been still.
    private static func changes(_ video: Video, plan: LabWebStitchPlan) async throws -> [Int] {
        guard let first = plan.stills.first, !plan.onsets.isEmpty else { return [] }
        let width = watchWidth
        let height = max(2, Int((Double(width) * Double(video.height) / Double(video.width) / 2).rounded()) * 2)
        let screen = first.screen
        let x0 = max(0, Int(screen.x * Double(width)) + 1), x1 = min(width, Int(screen.maxX * Double(width)) - 1)
        let y0 = max(0, Int(screen.y * Double(height)) + 1), y1 = min(height, Int(screen.maxY * Double(height)) - 1)
        guard x1 > x0, y1 > y0 else { return [] }
        var previous = [UInt8](repeating: 0, count: (x1 - x0) * (y1 - y0))
        var now = previous
        var have = false
        var lastChange = Int.min / 2
        var onsets: [Int] = []
        let reach = LabWebStitchRules.offsetReachMs + 100
        // Only around the logged scrolls, so a long take is not decoded for nothing.
        var ranges: [(Int, Int)] = []
        for t in plan.onsets {
            let range = (t - reach - LabWebStitchRules.quietMs, t + reach)
            if let last = ranges.last, range.0 <= last.1 + 1_000 { ranges[ranges.count - 1].1 = range.1 } else { ranges.append(range) }
        }
        for range in ranges {
            have = false
            lastChange = Int.min / 2
            try await read(video, from: range.0, to: range.1, width: width, height: height,
                           format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) { buffer, ms in
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return true }
                let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
                now.withUnsafeMutableBytes { out in
                    for y in y0..<y1 { memcpy(out.baseAddress! + (y - y0) * (x1 - x0), base + y * stride + x0, x1 - x0) }
                }
                if have {
                    var different = 0
                    for i in 0..<now.count where abs(Int(now[i]) - Int(previous[i])) > 24 { different += 1 }
                    if different * 100 > now.count {
                        if ms - lastChange >= LabWebStitchRules.quietMs { onsets.append(ms) }
                        lastChange = ms
                    }
                }
                swap(&previous, &now)
                have = true
                return true
            }
        }
        return onsets
    }

    // MARK: One picture of the window

    /// The window as it was, at the page picture's scale. Alpha 255: seen; 254: covered; 1: a bar, drawn once; 0: left out.
    private struct Window {
        var width: Int
        var height: Int
        var pixels: [UInt8]

        /// Null when the display's window is not inside the video.
        init?(_ buffer: CVPixelBuffer, still: LabWebStill, scale: Double) {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            let videoWidth = CVPixelBufferGetWidth(buffer), videoHeight = CVPixelBufferGetHeight(buffer)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let x = Int((still.screen.x * Double(videoWidth)).rounded()), y = Int((still.screen.y * Double(videoHeight)).rounded())
            let w = min(videoWidth - x, Int((still.screen.w * Double(videoWidth)).rounded()))
            let h = min(videoHeight - y, Int((still.screen.h * Double(videoHeight)).rounded()))
            let outW = Int((still.window.w * scale).rounded()), outH = Int((still.window.h * scale).rounded())
            guard x >= 0, y >= 0, w > 0, h > 0, outW > 0, outH > 0 else { return nil }
            width = outW
            height = outH
            pixels = [UInt8](repeating: 0, count: outW * outH * 4)
            var source = vImage_Buffer(data: base + y * stride + x * 4, height: vImagePixelCount(h), width: vImagePixelCount(w),
                                       rowBytes: stride)
            let done = pixels.withUnsafeMutableBytes { out -> Bool in
                if outW == w, outH == h {
                    for row in 0..<h { memcpy(out.baseAddress! + row * outW * 4, source.data + row * stride, w * 4) }
                    return true
                }
                var target = vImage_Buffer(data: out.baseAddress, height: vImagePixelCount(outH), width: vImagePixelCount(outW),
                                           rowBytes: outW * 4)
                return vImageScale_ARGB8888(&source, &target, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            }
            guard done else { return nil }
            pixels.withUnsafeMutableBufferPointer { p in
                for i in Swift.stride(from: 3, to: p.count, by: 4) { p[i] = 255 }
            }
            if still.topBar > 0 { fill(LabWebRect(x: 0, y: 0, w: still.window.w, h: still.topBar), scale: scale, as: .bar) }
            if still.bottomBar > 0 {
                fill(LabWebRect(x: 0, y: still.window.h - still.bottomBar, w: still.window.w, h: still.bottomBar), scale: scale,
                     as: .bar)
            }
            for rect in still.floating + still.scrolledBoxes { fill(rect, scale: scale, as: .clear) }
            cover(still.covers, scale: scale)
        }

        mutating func cover(_ rects: [LabWebRect], scale: Double) {
            for rect in rects { fill(rect, scale: scale, as: .cover) }
        }

        private enum Fill { case bar, clear, cover }

        private mutating func fill(_ rect: LabWebRect, scale: Double, as kind: Fill) {
            let x0 = max(0, Int((rect.x * scale).rounded(.down))), x1 = min(width, Int((rect.maxX * scale).rounded(.up)))
            let y0 = max(0, Int((rect.y * scale).rounded(.down))), y1 = min(height, Int((rect.maxY * scale).rounded(.up)))
            guard x1 > x0, y1 > y0 else { return }
            let row = width
            pixels.withUnsafeMutableBufferPointer { p in
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        let i = (y * row + x) * 4
                        switch kind {
                        case .bar: if p[i + 3] != 0 { p[i + 3] = 1 }
                        case .clear: p[i + 3] = 0
                        case .cover:
                            if p[i + 3] == 0 { continue }
                            p[i] = LabWebStitcher.coverGrey; p[i + 1] = LabWebStitcher.coverGrey
                            p[i + 2] = LabWebStitcher.coverGrey
                            if p[i + 3] != 1 { p[i + 3] = 254 }
                        }
                    }
                }
            }
        }

        func rows() -> LabWebStitchRules.Rows {
            var rows = LabWebStitchRules.Rows(count: height)
            pixels.withUnsafeBufferPointer { p in
                for y in 0..<height { LabWebStitcher.brightness(p.baseAddress! + y * width * 4, width: width, into: &rows, row: y) }
            }
            return rows
        }
    }

    /// One row's brightness per segment; -1 for a segment with anything covered, left out or never drawn.
    private static func brightness(_ pixels: UnsafePointer<UInt8>, width: Int, into rows: inout LabWebStitchRules.Rows, row: Int) {
        let segments = LabWebStitchRules.segments
        for s in 0..<segments {
            let from = width * s / segments, to = width * (s + 1) / segments
            var sum = 0, n = 0, whole = true
            var x = from
            while x < to {
                let i = x * 4
                if pixels[i + 3] != 255 { whole = false; break }
                sum += (Int(pixels[i]) * 29 + Int(pixels[i + 1]) * 150 + Int(pixels[i + 2]) * 77) >> 8
                n += 1
                x += 2
            }
            rows.values[row * segments + s] = whole && n > 0 ? Int16(sum / n) : -1
        }
    }

    // MARK: The page

    private struct Canvas {
        let width: Int
        let height: Int
        let pixels: UnsafeMutablePointer<UInt8>
        var rows: LabWebStitchRules.Rows
        /// The page height each row was last drawn at, counted.
        var drawn: [Int]

        init(width: Int, height: Int) {
            self.width = width
            self.height = height
            pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: width * height * 4)
            pixels.initialize(repeating: 0, count: width * height * 4)
            rows = LabWebStitchRules.Rows(count: height)
            drawn = [Int](repeating: -1, count: height)
        }

        /// Draws rows `from..<to` of `window` with its left top at (x, y). Left-out pixels leave what was there. With
        /// `bar`, the bar's pixels are drawn too, only where nothing is yet.
        mutating func draw(_ window: Window, x: Int, y: Int, from: Int = 0, to: Int? = nil, bar: Bool = false, generation: Int) {
            let w = min(window.width, width - x)
            guard w > 0, x >= 0 else { return }
            window.pixels.withUnsafeBytes { source in
                for row in max(from, -y)..<max(max(from, -y), min(to ?? window.height, height - y)) {
                    // A whole pixel at a time; alpha is its top byte.
                    let s = (source.baseAddress! + row * window.width * 4).assumingMemoryBound(to: UInt32.self)
                    let d = UnsafeMutableRawPointer(pixels + ((y + row) * width + x) * 4).assumingMemoryBound(to: UInt32.self)
                    var any = false
                    var i = 0
                    while i < w {
                        let pixel = s[i]
                        if pixel >= 0x0200_0000 {
                            d[i] = pixel
                            any = true
                        } else if bar, pixel >= 0x0100_0000, d[i] < 0x0100_0000 {
                            d[i] = pixel | 0xFF00_0000
                            any = true
                        }
                        i += 1
                    }
                    if any {
                        drawn[y + row] = generation
                        LabWebStitcher.brightness(pixels + (y + row) * width * 4, width: width, into: &rows, row: y + row)
                    }
                }
            }
        }

        mutating func cover(_ rect: LabWebRect, scale: Double) {
            let x0 = max(0, Int((rect.x * scale).rounded(.down))), x1 = min(width, Int((rect.maxX * scale).rounded(.up)))
            let y0 = max(0, Int((rect.y * scale).rounded(.down))), y1 = min(height, Int((rect.maxY * scale).rounded(.up)))
            guard x1 > x0, y1 > y0 else { return }
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let i = (y * width + x) * 4
                    if pixels[i + 3] == 0 { continue }
                    pixels[i] = LabWebStitcher.coverGrey; pixels[i + 1] = LabWebStitcher.coverGrey
                    pixels[i + 2] = LabWebStitcher.coverGrey; pixels[i + 3] = 254
                }
            }
        }

        /// The image owns the buffer from here, cut to `keep` rows; nothing is copied.
        func image(rows keep: Int) -> CGImage? {
            let length = width * keep * 4
            for i in stride(from: 3, to: length, by: 4) where pixels[i] == 254 { pixels[i] = 255 }
            guard let provider = CGDataProvider(dataInfo: nil, data: pixels, size: length, releaseData: { _, data, _ in
                data.assumingMemoryBound(to: UInt8.self).deallocate()
            }) else { pixels.deallocate(); return nil }
            return CGImage(width: width, height: keep, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                            .union(.byteOrder32Little),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    // MARK: Putting it together

    /// A picture to take: a still stretch, near its start to check against and near its end to draw.
    private struct Take {
        var still: LabWebStill
        var early: Int
        var late: Int
    }

    private static func make(screen: URL, plan: LabWebStitchPlan, maxPixels: Int,
                             progress: @Sendable (Double) -> Void) async throws -> LabWebPagePicture {
        guard !plan.stills.isEmpty else { throw Failure.nothingToShow }
        let video = try await open(screen)
        let seen = try await changes(video, plan: plan)
        let measured = LabWebStitchRules.offset(logged: plan.onsets, seen: seen, frameMs: video.frameMs)
        let offset = measured?.ms ?? 0
        let margin = measured == nil ? LabWebStitchRules.blindMarginMs : LabWebStitchRules.marginMs
        progress(0.3)

        let takes = plan.stills.compactMap { still -> Take? in
            let early = still.start + offset + margin, late = still.end + offset - margin
            return late >= early ? Take(still: still, early: early, late: late) : nil
        }
        guard let first = takes.first, let last = takes.last else { throw Failure.nothingToShow }

        let pageWidth = plan.stills.map(\.pageWidth).max() ?? first.still.window.w
        let pageHeight = max(1, plan.stills.map(\.pageHeight).max() ?? 1)
        var scale = first.still.screen.w * Double(video.width) / first.still.window.w
        let pixels = pageWidth * pageHeight * scale * scale
        if pixels > Double(maxPixels) { scale *= (Double(maxPixels) / pixels).squareRoot() }
        var canvas = Canvas(width: max(1, Int((pageWidth * scale).rounded(.down))),
                            height: max(1, Int((pageHeight * scale).rounded(.down))))
        var handedOver = false
        defer { if !handedOver { canvas.pixels.deallocate() } }

        var used = 0, moved = 0, dropped = 0
        var generation = 0
        var drawnHeight = first.still.pageHeight
        var topBar: (window: Window, scroll: Double, still: LabWebStill)?
        var bottomBar: (window: Window, scroll: Double, still: LabWebStill)?

        /// Draws one picture where the log puts it, `lower` rows further down when the video shows it had moved.
        func place(_ picture: Window, _ still: LabWebStill, lower: Int = 0) {
            var window = picture
            var scroll = still.window.y + Double(lower) / scale
            var at = Int((still.window.y * scale).rounded()) + lower
            var shift = lower
            if shift != 0 { window.cover(still.covers.map { $0.offset(0, -Double(lower) / scale) }, scale: scale) }
            switch LabWebStitchRules.fit(window.rows(), on: canvas.rows, at: at, reach: window.height) {
            case .agrees, .unknown: break
            case .moved(let rows):
                at += rows
                shift += rows
                scroll += Double(rows) / scale
                window.cover(still.covers.map { $0.offset(0, -Double(shift) / scale) }, scale: scale)
                moved += 1
            case .differs:
                // After typing, a picture that cannot be placed for certain could show a field where no cover is.
                if still.typed, (LabWebStitchRules.samePlaceShare(window.rows(), on: canvas.rows, at: at) ?? 0) < 0.5 {
                    dropped += 1
                    return
                }
            }
            canvas.draw(window, x: Int((still.window.x * scale).rounded()), y: at, generation: generation)
            used += 1
            // Bars are drawn once, as they look nearest the top (and the bottom) of the page.
            if still.topBar > 0, topBar.map({ scroll < $0.scroll }) ?? true { topBar = (window, scroll, still) }
            if still.bottomBar > 0, bottomBar.map({ scroll >= $0.scroll }) ?? true { bottomBar = (window, scroll, still) }
        }

        func draw(_ take: Take, early: Window?, late: Window?) {
            let still = take.still
            if abs(still.pageHeight - drawnHeight) > max(4, 0.01 * drawnHeight) { generation += 1; drawnHeight = still.pageHeight }
            // Something moved that the log never said: the picture from before is the one the log describes, and the
            // one after belongs as far from it as the two are apart.
            if let early, let late {
                let a = early.rows(), b = late.rows()
                if case .moved(let rows) = LabWebStitchRules.fit(b, on: a, at: 0, reach: b.count * 3 / 4) {
                    place(early, still)
                    place(late, still, lower: rows)
                    moved += 1
                    return
                }
            }
            guard let window = late ?? early else { dropped += 1; return }
            place(window, still)
        }

        // One pass, in time order: each take's two moments are the last picture at or before them.
        var index = 0
        var early: Window?
        var late: Window?
        var held: CVPixelBuffer?
        var wantEarly = true
        func settle(before ms: Int) {
            while index < takes.count, let buffer = held {
                let take = takes[index]
                if wantEarly {
                    guard take.early < ms else { return }
                    early = Window(buffer, still: take.still, scale: scale)
                    wantEarly = false
                }
                guard take.late < ms else { return }
                late = Window(buffer, still: take.still, scale: scale)
                draw(take, early: early, late: late)
                index += 1
                wantEarly = true
                early = nil
                late = nil
                if index % 8 == 0 { progress(0.3 + 0.65 * Double(index) / Double(takes.count)) }
            }
        }
        try await read(video, from: first.early - 1_000, to: last.late + 200, width: video.width, height: video.height,
                       format: kCVPixelFormatType_32BGRA) { buffer, ms in
            settle(before: ms)
            held = buffer
            return index < takes.count
        }
        settle(before: Int.max)
        guard used > 0 else { throw Failure.nothingToShow }

        let finalHeight = takes.last!.still.pageHeight
        let keep = max(1, min(canvas.height, Int((finalHeight * scale).rounded(.down))))
        if let bar = topBar {
            canvas.draw(bar.window, x: 0, y: 0, to: Int((bar.still.topBar * scale).rounded(.up)), bar: true, generation: generation)
        }
        if let bar = bottomBar {
            let height = Int((bar.still.bottomBar * scale).rounded(.down))
            canvas.draw(bar.window, x: 0, y: keep - bar.window.height, from: bar.window.height - height, bar: true,
                        generation: generation)
        }
        // Fields once more, on the page itself.
        for field in plan.pageFields {
            canvas.cover(LabWebRect(x: field.x - 2, y: field.y - 2, w: field.w + 4, h: field.h + 4), scale: scale)
        }

        var unseenRows: [ClosedRange<Double>] = []
        var clear = 0
        var stale = 0
        var from: Int?
        for y in 0..<keep {
            var rowClear = 0
            for x in 0..<canvas.width where canvas.pixels[(y * canvas.width + x) * 4 + 3] == 0 { rowClear += 1 }
            clear += rowClear
            if canvas.drawn[y] >= 0, canvas.drawn[y] < generation { stale += 1 }
            if rowClear == canvas.width { from = from ?? y }
            else if let f = from { unseenRows.append(Double(f) / scale...Double(y) / scale); from = nil }
        }
        if let f = from { unseenRows.append(Double(f) / scale...Double(keep) / scale) }

        var notes = plan.notes
        if measured == nil { notes.append("The log's clock could not be checked against the video: no scroll was found in both.") }
        handedOver = true
        guard let image = canvas.image(rows: keep) else { throw Failure.unreadable("The picture could not be made.") }
        progress(1)
        return LabWebPagePicture(image: image, scale: scale, unseenShare: Double(clear) / Double(canvas.width * keep),
                                 unseen: unseenRows, staleShare: Double(stale) / Double(keep), offsetMs: offset,
                                 offsetMatches: measured?.matches ?? 0, picturesUsed: used, picturesMoved: moved,
                                 picturesDropped: dropped, coveredFields: plan.coveredFields, unplacedFields: plan.unplacedFields,
                                 notes: notes)
    }
}
