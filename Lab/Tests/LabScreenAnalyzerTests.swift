import AVFoundation
import XCTest

final class LabScreenAnalyzerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lab-screens-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// H.264 with a picture only where `pictures` says, as a still screen records.
    private func movie(_ pictures: [(ms: Int, seed: Int)], endMs: Int) async throws -> URL {
        let url = folder.appendingPathComponent("screen.mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 960, AVVideoHeightKey: 540])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 960, kCVPixelBufferHeightKey as String: 540])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for picture in pictures {
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &made)
            let buffer = try XCTUnwrap(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let page = LabTestPage.grid(picture.seed)
            for y in 0..<540 {
                for x in 0..<960 {
                    let v = page.pixels[(y / 2) * 480 + x / 2]
                    for c in 0..<3 { base[y * stride + x * 4 + c] = v }
                    base[y * stride + x * 4 + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(picture.ms), timescale: 1000)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(endMs), timescale: 1000))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    func testAStillScreenWithFewPicturesAndALateFirstOne() async throws {
        let url = try await movie([(1000, 1), (4000, 2), (8000, 1)], endMs: 11_000)
        var track = LabPointerTrack(t: [1000], x: [0.5], y: [0.5])
        track.clicks = [LabPointerClick(t: 2500, x: 0.5, y: 0.5, button: "left"), LabPointerClick(t: 3800, x: 0.5, y: 0.5, button: "left")]
        let file = try await LabScreenAnalyzer.analyze(screen: url, pointer: track) { _ in }
        XCTAssertEqual(file.version, LabScreenFile.currentVersion)
        XCTAssertEqual(file.screens.count, 2)
        XCTAssertEqual(file.visits.map(\.screen), [1, 2, 1])
        XCTAssertEqual(Double(file.visits[0].startMs), 1000, accuracy: 40)
        XCTAssertEqual(Double(file.visits[1].startMs), 4000, accuracy: 220)
        XCTAssertEqual(Double(file.visits[2].startMs), 8000, accuracy: 220)
        XCTAssertEqual(Double(file.visits[2].endMs), 11_000, accuracy: 40)
        XCTAssertEqual(file.unansweredClicks, [2500], "the screen changed 200 ms after the second click")
    }

    func testCancellingStopsIt() async throws {
        let url = try await movie((0..<60).map { ($0 * 100, $0) }, endMs: 6000)
        let work = Task { try await LabScreenAnalyzer.analyze(screen: url, pointer: nil) { _ in } }
        work.cancel()
        do { _ = try await work.value; XCTFail("not cancelled") } catch is CancellationError {}
    }

    func testAMissingFileThrows() async {
        do {
            _ = try await LabScreenAnalyzer.analyze(screen: folder.appendingPathComponent("none.mp4"), pointer: nil) { _ in }
            XCTFail("read nothing")
        } catch {}
    }

    func testTheStoreRoundTripsAndAnUnknownVersionIsNothing() throws {
        let take = folder.appendingPathComponent("Take 1.mp4")
        XCTAssertNil(LabScreenStore.load(device: "Pixel", for: take))
        var file = LabScreenFile(screens: [LabScreen(id: 1, scrollOf: nil, stillMs: 200), LabScreen(id: 2, scrollOf: 1, stillMs: 900)],
                                 visits: [LabScreenVisit(screen: 1, startMs: 0, endMs: 800)], unansweredClicks: [300])
        XCTAssertTrue(LabScreenStore.save(file, device: "Pixel", for: take))
        XCTAssertEqual(LabScreenStore.load(device: "Pixel", for: take), file)
        XCTAssertNil(LabScreenStore.load(device: "Other", for: take))
        file.version = 2
        XCTAssertTrue(LabScreenStore.save(file, device: "Pixel", for: take))
        XCTAssertNil(LabScreenStore.load(device: "Pixel", for: take))
    }
}
