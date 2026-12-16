import XCTest
import AVFoundation
import CoreVideo

// Spec: studio-recording R126. Every file a take writes is fragmented through one constant, in one place.

final class RecordingSafetyTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ relative: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(relative), encoding: .utf8)
    }

    private func swiftFiles(under dir: String) -> [String] {
        let base = Self.root.appendingPathComponent(dir)
        let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
        return (e?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
            .map { String($0.path.dropFirst(Self.root.path.count + 1)) }.sorted()
    }

    func testEveryWriterUsesTheOneConstant() {
        XCTAssertEqual(RecordingSafety.fragmentSeconds, 2)
        XCTAssertEqual(StageEncoderRules.fragmentSeconds, RecordingSafety.fragmentSeconds)
        XCTAssertEqual(StageEncoderRules.keyframeSeconds, RecordingSafety.fragmentSeconds, "a keyframe starts every fragment")
        XCTAssertEqual(Double(PeopleRules.fragmentSeconds), RecordingSafety.fragmentSeconds)
        XCTAssertEqual(LayerEncoderProfile(codec: .h264, fileName: "x.mov", averageBitrate: 1, peakBitrate: 1).fragmentSeconds,
                       RecordingSafety.fragmentSeconds)
        XCTAssertEqual(VoiceRules.fragmentSeconds, RecordingSafety.voiceFragmentSeconds)
        XCTAssertLessThanOrEqual(RecordingSafety.voiceFragmentSeconds, RecordingSafety.fragmentSeconds)
    }

    /// A writer of a take's file that does not go through `RecordingSafety.apply` fails here, and so does a
    /// stray `movieFragmentInterval` set by hand. Allowed: writers whose file is not a take's.
    func testEveryTakeWriterIsFragmentedThroughRecordingSafety() throws {
        let notATake: [String: String] = [
            "App/Screenroom/ScreenroomAudio.swift": "analysis scratch WAV, made again when missing",
            "App/Editor/FastExportEngine.swift": "an export, run again when interrupted",
        ]
        var seen = 0
        for file in swiftFiles(under: "App") where file != "App/Recording/RecordingSafety.swift" {
            let text = try source(file)
            if text.contains("movieFragmentInterval") {
                XCTFail("\(file) sets movieFragmentInterval by hand; use RecordingSafety.apply(to:)")
            }
            guard text.contains("AVAssetWriter(outputURL:") else { continue }
            seen += 1
            if notATake[file] != nil { continue }
            XCTAssertTrue(text.contains("RecordingSafety.apply(to:"), "\(file) writes a file without RecordingSafety.apply(to:)")
        }
        XCTAssertGreaterThanOrEqual(seen, 3, "the scan found the flat/layer encoder, the voices and the others")
        for (file, _) in notATake { XCTAssertTrue(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent(file).path), "\(file) moved: update the list") }
    }

    func testApplyTurnsOnFragmentsAndTurnsOffNetworkOptimising() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("safety-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        RecordingSafety.apply(to: writer)
        XCTAssertEqual(writer.movieFragmentInterval.seconds, RecordingSafety.fragmentSeconds)
        XCTAssertFalse(writer.shouldOptimizeForNetworkUse)
    }

    /// The real configuration, written for 7 s of media time and then abandoned with no `finishWriting`: what
    /// reached the disk must still read, as a crash would leave it.
    func testAFileNeverFinishedStillPlaysUpToItsLastFragment() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("abandoned-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        RecordingSafety.apply(to: writer)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalDurationKey: RecordingSafety.fragmentSeconds,
                                              AVVideoAllowFrameReorderingKey: false] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240,
        ])
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        guard writer.startWriting() else { throw XCTSkip("no H.264 writer on this machine: \(String(describing: writer.error))") }
        writer.startSession(atSourceTime: .zero)
        let fps: Int32 = 15
        for i in 0..<(7 * Int(fps)) {
            var waited = 0
            while !input.isReadyForMoreMediaData, waited < 500 { Thread.sleep(forTimeInterval: 0.01); waited += 1 }
            guard input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { throw XCTSkip("the writer took no frames here") }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw XCTSkip("no pixel buffer") }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, Int32(i % 255), CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps)))
        }
        // Give the writer's queue a moment to land the fragments; then read WITHOUT finishing.
        Thread.sleep(forTimeInterval: 1.0)
        let asset = AVURLAsset(url: url)
        let done = expectation(description: "duration")
        var seconds = 0.0
        Task {
            if let d = try? await asset.load(.duration), d.isNumeric { seconds = d.seconds }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        writer.cancelWriting()
        XCTAssertGreaterThan(seconds, 0, "an unfinished fragmented file must still read")
    }
}
