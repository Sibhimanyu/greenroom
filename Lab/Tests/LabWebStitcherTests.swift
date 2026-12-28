//
//  LabWebStitcherTests.swift
//
//  The page picture against made-up screen recordings (H.264, 30 a second) drawn from a known tall page: the clock
//  off by a known amount, scrolls, a tab switch, a fixed header, a form field with something typed in it.
//
import AVFoundation
import CoreGraphics
import XCTest

/// A page, a screen, and a tester scrolling it.
struct LabWebFilm {
    static let screenWidth = 960, screenHeight = 600
    /// The window on the display, in video pixels.
    static let windowX = 96, windowY = 60
    static let header = 48

    var seed: UInt64
    var width: Int
    var height: Int
    var window: Int
    var pageWidth: Int
    var pageHeight: Int
    /// Video pixels for one CSS pixel. Everything here is in video pixels; the log is in CSS pixels.
    var zoom = 1.0
    /// The log's own times wander by up to this.
    var jitter = 0
    var page: [UInt32] = []

    /// (log time, scroll, in front, typed)
    var states: [(t: Int, scroll: Int, on: Bool, typed: Bool)] = []
    var offset: Int
    var end = 0
    var lost: Set<Int> = []
    /// From this log time the block of the page at rows 100 to 260 shows something else.
    var changesAt: Int?
    var field = LabWebRect(x: 40, y: 700, w: 300, h: 40)

    static let secret: UInt32 = 0xFFFF00FF
    static let newContent: UInt32 = 0xFF2060C0

    init(seed: UInt64, offset: Int, pageHeight: Int = 2_400, pageWidth: Int = 800, window: Int = 500, smooth: Bool = true) {
        var random = LabWebRandom(seed)
        self.seed = seed
        self.offset = offset
        self.pageWidth = pageWidth
        self.pageHeight = pageHeight
        self.window = window
        width = pageWidth
        height = window
        field.y = Double(random.int(300...(pageHeight - 200)))
        page = Self.paint(width: pageWidth, height: pageHeight, random: &random)
        var t = 500, scroll = 0, typed = false
        states.append((t, 0, true, false))
        t += 1_500
        var steps = 0
        while steps < 12 {
            steps += 1
            var next = max(0, min(pageHeight - window, scroll + random.int(-250...420)))
            // Go to the field once and type in it.
            if steps == 4 { next = max(0, min(pageHeight - window, Int(field.y) - 200)) }
            if smooth, random.chance(0.5) {
                let from = scroll
                for i in 1...6 { states.append((t, from + (next - from) * i / 6, true, typed)); t += 50 }
            } else {
                states.append((t, next, true, typed))
            }
            scroll = next
            t += random.int(600...1_500)
            if steps == 4 { typed = true; states.append((t, scroll, true, true)); t += 900 }
            if steps == 7 {
                states.append((t, scroll, false, typed))
                t += 1_200
                states.append((t, scroll, true, typed))
                t += 900
            }
        }
        end = t + 400
    }

    private static func paint(width: Int, height: Int, random: inout LabWebRandom) -> [UInt32] {
        var page = [UInt32](repeating: 0xFFF4F4F2, count: width * height)
        func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ colour: UInt32) {
            let left = max(0, x), right = min(width, x + w)
            for row in max(0, y)..<max(max(0, y), min(height, y + h)) where right > left {
                for column in left..<right { page[row * width + column] = colour }
            }
        }
        var y = 60
        while y < height - 30 {
            if random.chance(0.25) {
                let shade = UInt32(random.int(40...220))
                box(random.int(10...200), y, random.int(200...560), random.int(60...140),
                    0xFF000000 | shade << 16 | UInt32(random.int(40...220)) << 8 | UInt32(random.int(40...220)))
                y += 160
            } else {
                // Words: short dark strokes.
                var x = 30
                let right = random.int(300...(width - 30))
                while x < right {
                    let w = random.int(12...60)
                    for stroke in stride(from: x, to: x + w, by: 5) { box(stroke, y + random.int(0...3), 3, random.int(8...14), 0xFF303030) }
                    x += w + 10
                }
                y += random.int(24...44)
            }
        }
        return page
    }

    var events: [LabWebEvent] {
        var random = LabWebRandom(seed &+ 77)
        let z = zoom
        let screen = [Double(Self.windowX) / Double(Self.screenWidth), Double(Self.windowY) / Double(Self.screenHeight),
                      Double(width) / Double(Self.screenWidth), Double(height) / Double(Self.screenHeight)]
        var out: [LabWebEvent] = []
        var start = LabWebEvent(t: states[0].t, visit: "v1", tab: "t1", kind: "visit.start")
        start.url = "https://shop.example/long"
        out.append(start)
        var layout = LabWebEvent(t: states[0].t + 200, visit: "v1", tab: "t1", kind: "layout")
        layout.els = [
            LabWebBox(el: LabWebElement(key: "logo", tag: "A"), rect: [0, 0, Double(pageWidth) / z, Double(Self.header) / z], fixed: true),
            LabWebBox(el: LabWebElement(key: "name", tag: "INPUT"), rect: [field.x / z, field.y / z, field.w / z, field.h / z],
                      fixed: false),
        ]
        out.append(layout)
        for (i, state) in states.enumerated() where !lost.contains(i) {
            var view = LabWebEvent(t: state.t + random.int(-jitter...jitter), visit: "v1", tab: "t1", kind: "view")
            view.rect = [0, Double(state.scroll) / z, Double(pageWidth) / z, Double(window) / z]
            view.page = [Double(pageWidth) / z, Double(pageHeight) / z]
            view.screen = screen
            view.on = state.on
            out.append(view)
            if state.typed, !out.contains(where: { $0.kind == "field" }) {
                var enter = LabWebEvent(t: state.t, visit: "v1", tab: "t1", kind: "field")
                enter.el = LabWebElement(key: "name", tag: "INPUT")
                enter.what = "enter"
                out.append(enter)
            }
        }
        var gone = LabWebEvent(t: end, visit: "v1", tab: "t1", kind: "visit.end")
        gone.how = "ended"
        out.append(gone)
        return out.sorted { $0.t < $1.t }
    }

    var take: LabWebTake { LabWebTake(tester: "T", web: LabWebFile(url: "https://shop.example/long", events: events), endMs: end) }

    /// What the display shows at a video time.
    private func draw(_ ms: Int, into base: UnsafeMutablePointer<UInt32>, stride: Int) {
        let state = states.last { $0.t + offset <= ms } ?? states[0]
        func fill(_ row: UnsafeMutablePointer<UInt32>, _ count: Int, _ colour: UInt32) {
            var colour = colour
            memset_pattern4(row, &colour, count * 4)
        }
        for y in 0..<Self.screenHeight { fill(base + y * stride, Self.screenWidth, y < Self.windowY ? 0xFFB0B0B8 : 0xFF404048) }
        for y in 0..<window {
            let row = base + (Self.windowY + y) * stride + Self.windowX
            if !state.on {
                for x in Swift.stride(from: 0, to: width, by: 40) {
                    fill(row + x, min(40, width - x), (x / 40 + y / 40) % 2 == 0 ? 0xFF205080 : 0xFF802050)
                }
                continue
            }
            let pageY = state.scroll + y
            page.withUnsafeBufferPointer { p in
                _ = memcpy(row, p.baseAddress! + pageY * pageWidth, pageWidth * 4)
            }
            if let changesAt, ms >= changesAt + offset, pageY >= 100, pageY < 260 { fill(row + 100, 300, Self.newContent) }
            if state.typed, Double(pageY) >= field.y + 10, Double(pageY) < field.y + 30 {
                fill(row + Int(field.x) + 8, 192, Self.secret)
            }
            if y < Self.header {
                for x in Swift.stride(from: 0, to: width, by: 60) {
                    fill(row + x, min(60, width - x), (x / 60) % 2 == 0 ? 0xFF186048 : 0xFF103828)
                }
            }
        }
    }

    func write(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Self.screenWidth, AVVideoHeightKey: Self.screenHeight,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000, AVVideoMaxKeyFrameIntervalKey: 60],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.screenWidth, kCVPixelBufferHeightKey as String: Self.screenHeight,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var frame = 0
        while frame * 1000 / 30 < end + offset + 300 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            draw(frame * 1000 / 30, into: CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt32.self),
                 stride: CVPixelBufferGetBytesPerRow(buffer!) / 4)
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
            frame += 1
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    // MARK: Truth

    /// Page rows that were on screen, not under the header, long enough to be taken (400 ms still).
    var seenRows: [Bool] {
        var seen = [Bool](repeating: false, count: pageHeight)
        for (i, s) in states.enumerated() where s.on {
            let until = i + 1 < states.count ? states[i + 1].t : end
            guard until - s.t >= 400 else { continue }
            for y in s.scroll + Self.header..<min(pageHeight, s.scroll + window) { seen[y] = true }
            if s.scroll == 0 { for y in 0..<Self.header { seen[y] = true } }
        }
        return seen
    }
}

struct LabWebPictureScore: CustomStringConvertible {
    var offsetError: Int
    var shiftMax: Int
    /// Mean absolute difference per channel on what was drawn, fields and header left out.
    var difference: Double
    /// Share of the page truly seen and left clear; drawn but never seen.
    var missed: Double
    var invented: Double
    var secret: Int

    var description: String {
        String(format: "clock error %d ms, picture offset max %d px, difference %.2f/255, seen but blank %.2f%%, drawn but unseen %.2f%%, typed pixels %d",
               offsetError, shiftMax, difference, missed * 100, invented * 100, secret)
    }

    init(_ picture: LabWebPagePicture, _ film: LabWebFilm) {
        let w = picture.image.width, h = picture.image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.draw(picture.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        offsetError = picture.offsetMs - film.offset
        let covered = LabWebRect(x: film.field.x - 10, y: film.field.y - 10, w: film.field.w + 20, h: film.field.h + 20)
        func luma(_ b: Int, _ g: Int, _ r: Int) -> Int { (b * 29 + g * 150 + r * 77) >> 8 }
        func truth(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let v = film.page[y * film.pageWidth + x]
            return (Int(v & 255), Int(v >> 8 & 255), Int(v >> 16 & 255))
        }
        func skip(_ x: Int, _ y: Int) -> Bool {
            y < LabWebFilm.header || (Double(x) >= covered.x && Double(x) < covered.maxX && Double(y) >= covered.y && Double(y) < covered.maxY)
        }
        var sum = 0.0, n = 0, typed = 0
        var rows = [Bool](repeating: false, count: h)
        for y in 0..<min(h, film.pageHeight) {
            for x in 0..<min(w, film.pageWidth) {
                let i = (y * w + x) * 4
                guard pixels[i + 3] != 0 else { continue }
                rows[y] = true
                // The typed colour where the page itself has no such colour (some of its blocks are near it).
                if pixels[i] > 180, pixels[i + 1] < 90, pixels[i + 2] > 180 {
                    let t = truth(x, y)
                    if !(t.0 > 170 && t.1 < 100 && t.2 > 170) { typed += 1 }
                }
                if skip(x, y) { continue }
                let t = truth(x, y)
                sum += Double(abs(Int(pixels[i]) - t.0) + abs(Int(pixels[i + 1]) - t.1) + abs(Int(pixels[i + 2]) - t.2)) / 3
                n += 1
            }
        }
        difference = sum / Double(max(1, n))
        secret = typed
        // Every band of rows with something in it must sit where the page has it.
        var worst = 0
        for top in stride(from: LabWebFilm.header, to: min(h, film.pageHeight) - 100, by: 100) where rows[top..<top + 100].allSatisfy({ $0 }) {
            var best = (error: Double.infinity, shift: 0), flat = true
            for shift in -60...60 where top + shift >= 0 && top + 100 + shift <= film.pageHeight {
                var error = 0, count = 0
                for y in stride(from: top, to: top + 100, by: 1) {
                    for x in stride(from: 0, to: min(w, film.pageWidth), by: 3) where !skip(x, y) && pixels[(y * w + x) * 4 + 3] != 0 {
                        let i = (y * w + x) * 4
                        let t = truth(x, y + shift)
                        error += abs(luma(Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2])) - luma(t.0, t.1, t.2))
                        count += 1
                        if t.0 != 0xF2 { flat = false }
                    }
                }
                let mean = Double(error) / Double(max(1, count))
                if mean < best.error - 0.01 || (abs(mean - best.error) <= 0.01 && abs(shift) < abs(best.shift)) { best = (mean, shift) }
            }
            if !flat { worst = max(worst, abs(best.shift)) }
        }
        shiftMax = worst
        let seen = film.seenRows
        var missedRows = 0, inventedRows = 0, seenCount = 0
        for y in 0..<film.pageHeight {
            let drawn = y < h && rows[y]
            if seen[y] { seenCount += 1; if !drawn { missedRows += 1 } }
            else if drawn { inventedRows += 1 }
        }
        missed = Double(missedRows) / Double(max(1, seenCount))
        invented = Double(inventedRows) / Double(film.pageHeight)
    }
}

final class LabWebStitcherTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("labweb-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func stitch(_ film: LabWebFilm) async throws -> (LabWebPagePicture, LabWebPictureScore) {
        let url = folder.appendingPathComponent("\(film.seed)-\(film.offset).mp4")
        try await film.write(to: url)
        let picture = try await LabWebStitcher.picture(screen: url, take: film.take, visits: ["v1"])
        return (picture, LabWebPictureScore(picture, film))
    }

    /// `TEST_RUNNER_LAB_WEB_SEEDS=first-count` films other pages.
    func testPagePicturesAgainstTheKnownPage() async throws {
        var seeds: [UInt64] = [1, 2, 3, 4]
        if let text = ProcessInfo.processInfo.environment["LAB_WEB_SEEDS"] {
            let parts = text.split(separator: "-").compactMap { UInt64($0) }
            if parts.count == 2 { seeds = (0..<min(parts[1], 6)).map { parts[0] + $0 } }
        }
        let offsets = [-150, -70, 40, 150, 0, 110]
        for (i, seed) in seeds.enumerated() {
            var film = LabWebFilm(seed: seed, offset: offsets[i % offsets.count])
            // Half with a zoomed window and a log whose times wander.
            if i % 2 == 1 { film.zoom = 1.25; film.jitter = 15 }
            let (picture, score) = try await stitch(film)
            print("LABWEB picture seed \(seed): \(score); used \(picture.picturesUsed), moved \(picture.picturesMoved), dropped \(picture.picturesDropped), matches \(picture.offsetMatches)")
            XCTAssertLessThanOrEqual(abs(score.offsetError), 40)
            XCTAssertLessThanOrEqual(score.shiftMax, 1)
            XCTAssertLessThan(score.difference, 6)
            XCTAssertLessThan(score.missed, 0.02)
            XCTAssertLessThan(score.invented, 0.02)
            XCTAssertEqual(score.secret, 0)
        }
    }

    /// The check above can see typed text: with no word of the field, what was typed is in the picture.
    func testTypedTextIsCountedWhenNothingCoversIt() async throws {
        let film = LabWebFilm(seed: 2, offset: 0, smooth: false)
        var take = film.take
        take.web.events.removeAll { $0.kind == "field" }
        take.web.events = take.web.events.map { e in
            var e = e
            e.els?.removeAll { $0.el.tag == "INPUT" }
            return e
        }
        let url = folder.appendingPathComponent("uncovered.mp4")
        try await film.write(to: url)
        let picture = try await LabWebStitcher.picture(screen: url, take: take, visits: ["v1"])
        XCTAssertGreaterThan(LabWebPictureScore(picture, film).secret, 1_000)
    }

    func testScrollsTheLogLostAreCaught() async throws {
        var film = LabWebFilm(seed: 9, offset: 60, smooth: false)
        // Two scrolls never reach the log: the video moves and the log says nothing did.
        film.lost = [3, 6]
        let (picture, score) = try await stitch(film)
        print("LABWEB picture with two lost scrolls: \(score); moved \(picture.picturesMoved), dropped \(picture.picturesDropped)")
        XCTAssertLessThanOrEqual(score.shiftMax, 2)
        XCTAssertEqual(score.secret, 0)
    }

    func testLaterContentWinsWhenThePageChanged() async throws {
        var film = LabWebFilm(seed: 11, offset: -40, smooth: false)
        // Back to the top at the end, after the block there changed.
        film.changesAt = film.end
        film.states.append((film.end + 100, 0, true, true))
        film.end += 1_600
        let (picture, _) = try await stitch(film)
        let w = picture.image.width
        var pixels = [UInt8](repeating: 0, count: w * picture.image.height * 4)
        let context = CGContext(data: &pixels, width: w, height: picture.image.height, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.draw(picture.image, in: CGRect(x: 0, y: 0, width: w, height: picture.image.height))
        let i = (180 * w + 250) * 4
        XCTAssertEqual(Double(pixels[i]), 0xC0, accuracy: 20)
        XCTAssertEqual(Double(pixels[i + 2]), 0x20, accuracy: 20)
    }

    func testAVeryHighPageIsKeptWithinItsPixels() async throws {
        let film = LabWebFilm(seed: 5, offset: 30, pageHeight: 30_000)
        let url = folder.appendingPathComponent("high.mp4")
        try await film.write(to: url)
        let picture = try await LabWebStitcher.picture(screen: url, take: film.take, visits: ["v1"], maxPixels: 6_000_000)
        XCTAssertLessThanOrEqual(picture.image.width * picture.image.height, 6_000_000)
        XCTAssertEqual(Double(picture.image.height) / picture.scale, 30_000, accuracy: 3)
        XCTAssertGreaterThan(picture.unseenShare, 0.8)
        XCTAssertFalse(picture.unseen.isEmpty)
    }

    func testCancelling() async throws {
        let film = LabWebFilm(seed: 6, offset: 0)
        let url = folder.appendingPathComponent("cancel.mp4")
        try await film.write(to: url)
        let take = film.take
        let work = Task { try await LabWebStitcher.picture(screen: url, take: take, visits: ["v1"]) }
        work.cancel()
        do {
            _ = try await work.value
            XCTFail("not cancelled")
        } catch is CancellationError {}
    }
}
