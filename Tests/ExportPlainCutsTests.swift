import AVFoundation
import XCTest

/// A save with plain cuts goes through a video composition (a direct read of the joined-up track can hang for good).
/// It must lose nothing by that: every kept frame of the recording, at its own time, in its own colours. The
/// recording is made here, so what each frame holds is known; nothing is compared with the read that hangs.
final class ExportPlainCutsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ExportPlainCutsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private struct Clip {
        var name: String
        var codec: AVVideoCodecType = .h264
        var width = 320, height = 180
        /// How long each frame lasts, in 600ths of a second.
        var durations: [Int]
        var speed: [EditSpeedRange] = []
        var colour: (String, String, String)? = (AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunction_ITU_R_709_2,
                                                 AVVideoYCbCrMatrix_ITU_R_709_2)
    }

    private var clips: [Clip] {
        let uneven = (0..<80).map { [20, 40, 10, 20, 90, 20, 30][$0 % 7] }
        var short = [Int](repeating: 20, count: 90)
        short[12] = 1
        short[50] = 2
        return [
            Clip(name: "steady30", durations: [Int](repeating: 20, count: 90)),
            Clip(name: "steady60", durations: [Int](repeating: 10, count: 180)),
            Clip(name: "uneven", durations: uneven),
            Clip(name: "veryshort", durations: short),
            Clip(name: "faster", durations: [Int](repeating: 20, count: 90),
                 speed: [EditSpeedRange(start: 0.4, end: 1.2, factor: 2)]),
            Clip(name: "untagged", durations: [Int](repeating: 20, count: 90), colour: nil),
            Clip(name: "untaggedHD", width: 1280, height: 720, durations: [Int](repeating: 20, count: 90), colour: nil),
            Clip(name: "hlg", codec: .hevc, durations: [Int](repeating: 20, count: 90),
                 colour: (AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunction_ITU_R_2100_HLG,
                          AVVideoYCbCrMatrix_ITU_R_2020)),
        ]
    }

    private static let cuts = [(from: 0.0, to: 1.3), (from: 1.9, to: 3.0)]

    func testPlainCutsLoseNoFramesOrColour() async throws {
        for clip in clips {
            let source = try await make(clip)
            let pieces = Self.cuts.map {
                EditSequence.Piece(segmentIndex: 0, timelineStart: $0.from, timelineEnd: $0.to, srcStart: $0.from, srcEnd: $0.to)
            }
            var recipe = ExportRecipe(segmentURLs: [source], pieces: pieces, cropRectNormalized: nil, overlayAudio: nil)
            recipe.speedRanges = clip.speed
            let out = folder.appendingPathComponent("\(clip.name)-saved.mp4")
            let started = Date()
            try await VideoExporter.export(recipe: recipe, to: out, hevc: false, maxHeight: nil, fileType: .mp4,
                                           onProgress: { _ in })
            let took = Date().timeIntervalSince(started)

            let made = try await read(source), saved = try await read(out)
            // Every frame of the recording that is on screen during a kept stretch, at the time it then has.
            var expected: [(time: Double, frame: Frame)] = []
            var before = 0.0
            for cut in Self.cuts {
                for (index, frame) in made.frames.enumerated() {
                    let end = index + 1 < made.frames.count ? made.frames[index + 1].time : made.length
                    guard end > cut.from + 0.001, frame.time < cut.to - 0.001 else { continue }
                    var at = before + max(frame.time, cut.from) - cut.from
                    for range in clip.speed where at > range.start {
                        at -= (min(at, range.end) - range.start) * (1 - 1 / range.factor)
                    }
                    expected.append((at, frame))
                }
                before += min(cut.to, made.length) - cut.from
            }
            let length = before - clip.speed.reduce(0) { $0 + ($1.end - $1.start) * (1 - 1 / $1.factor) }

            var worst = 0.0, late = 0.0, others = 0
            for (want, got) in zip(expected, saved.frames) {
                worst = max(worst, zip(want.frame.colours, got.colours).map { abs($0 - $1) }.max() ?? 0)
                late = max(late, abs(want.time - got.time))
                if want.frame.bar != got.bar { others += 1 }
            }
            let line = "\(clip.name): frames \(expected.count)/\(saved.frames.count), length \(length)/\(saved.length), "
                + "colour off by \(worst), time off by \(late), other pictures \(others), tags \(made.tags)/\(saved.tags), "
                + String(format: "took %.2f s", took)
            print("PLAINCUTS \(line)")
            XCTAssertEqual(saved.frames.count, expected.count, line)
            XCTAssertEqual(others, 0, line)
            // The last picture is written whole, so a long one ends the file a little past the cut.
            XCTAssertGreaterThan(saved.length, length - 0.04, line)
            XCTAssertLessThan(saved.length, length + 0.2, line)
            XCTAssertLessThan(late, 0.004, line)
            XCTAssertLessThan(worst, 6, line)
            if clip.colour != nil { XCTAssertEqual(saved.tags, made.tags, line) }
        }
    }

    private struct Frame {
        var time: Double
        var colours: [Double]
        /// Where the moving bar is: which picture this is.
        var bar: Int
    }

    private struct Read {
        var frames: [Frame] = []
        var length = 0.0
        var tags: [String] = []
    }

    private func read(_ url: URL) async throws -> Read {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        var out = Read()
        out.length = try await asset.load(.duration).seconds
        let formats = try await tracks[0].load(.formatDescriptions)
        out.tags = [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction,
                    kCMFormatDescriptionExtension_YCbCrMatrix].map { key in
            formats.first.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: key) as? String } ?? "none"
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            // The stored numbers themselves (Y, Cb, Cr in the middle of each patch): no conversion to hide a shift.
            var colours: [Double] = []
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
            for plane in 0..<2 {
                let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!.assumingMemoryBound(to: UInt8.self)
                let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
                for patch in 0..<4 {
                    let x = (width * (2 * patch + 1) / 8) >> plane, y = (height / 4) >> plane
                    for part in 0..<(plane + 1) { colours.append(Double(base[y * row + x * (plane + 1) + part])) }
                }
            }
            let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let lit = (0..<width).filter { luma[(height * 3 / 4) * row + $0] > 128 }
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            out.frames.append(Frame(time: CMSampleBufferGetPresentationTimeStamp(sample).seconds, colours: colours,
                                    bar: lit.isEmpty ? -1 : (lit.reduce(0, +) / lit.count + 2) / 4))
        }
        out.frames.sort { $0.time < $1.time }
        return out
    }

    /// Four colour patches above a bar that moves with each frame.
    private func make(_ clip: Clip) async throws -> URL {
        let url = folder.appendingPathComponent("\(clip.name).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        var settings: [String: Any] = [AVVideoCodecKey: clip.codec, AVVideoWidthKey: clip.width, AVVideoHeightKey: clip.height]
        if let colour = clip.colour {
            settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: colour.0, AVVideoTransferFunctionKey: colour.1,
                                                   AVVideoYCbCrMatrixKey: colour.2]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.mediaTimeScale = 600
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: clip.width, kCVPixelBufferHeightKey as String: clip.height])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let patches: [[UInt8]] = [[40, 40, 220], [60, 200, 60], [230, 80, 40], [128, 128, 128]]   // BGR
        var at = 0
        for (index, length) in clip.durations.enumerated() {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let base = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRow(buffer!)
            let bar = index * 4 % (clip.width - 8)
            for y in 0..<clip.height {
                for x in 0..<clip.width {
                    let c = y < clip.height / 2 ? patches[x * 4 / clip.width] : (x >= bar && x < bar + 8 ? [235, 235, 235] : [20, 20, 20])
                    for i in 0..<3 { base[y * row + x * 4 + i] = c[i] }
                    base[y * row + x * 4 + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(at), timescale: 600)))
            at += length
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(at), timescale: 600))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }
}
