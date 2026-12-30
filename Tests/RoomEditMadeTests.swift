import AVFoundation
import XCTest

/// The made file (night 2, round 11): as long as said within a frame a cut, and picture and sound still together after
/// many cuts, with cuts at the very start, the very end and 0.05 s long. The made-up recording is white and sounding
/// at the same moments.
@MainActor final class RoomEditMadeTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditMadeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private let flashes = (0..<8).map { Double($0) + 0.4...Double($0) + 0.6 }

    private func recording(_ cuts: [ClosedRange<Double>], faster: ClosedRange<Double>? = nil) async throws -> (URL, EditTimeline) {
        let clip = folder.appendingPathComponent("source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: 8, on: flashes)
        let take = try RoomEditFixtures.take(from: clip, in: folder.appendingPathComponent("one"))
        var doc = RoomEditDocument()
        doc.apply { doc in
            doc.changes = cuts.map { RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: $0.lowerBound, end: $0.upperBound)]) }
            if let faster {
                doc.changes.append(RoomEditChange(kind: .faster, spans: [RoomEditSpan(start: faster.lowerBound, end: faster.upperBound)],
                                                  factor: 2))
            }
        }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        return (take, RoomEditDrawn.timeline(of: doc, old: nil, take: take, takeDuration: 8))
    }

    /// When the picture turns white, when the tone starts, and how long each of the two tracks is.
    private func onsets(_ file: URL) async throws
        -> (picture: [Double], sound: [Double], pictureLength: Double, soundLength: Double) {
        let asset = AVURLAsset(url: file)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let pictures = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderTrackOutput(track: try XCTUnwrap(video.first), outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        pictures.add(frames)
        XCTAssertTrue(pictures.startReading())
        var picture: [Double] = []
        var lit = false
        while let sample = frames.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let value = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)[1]
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            if value > 128 && !lit { picture.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
            lit = value > 128
        }
        let sounds = try AVAssetReader(asset: asset)
        let rate = 48_000.0
        let samples = AVAssetReaderTrackOutput(track: try XCTUnwrap(audio.first), outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false])
        sounds.add(samples)
        XCTAssertTrue(sounds.startReading())
        var sound: [Double] = []
        var quiet = 1.0, count = 0, start: Double?
        while let sample = samples.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            if start == nil { start = CMSampleBufferGetPresentationTimeStamp(sample).seconds }
            var floats = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            floats.withUnsafeMutableBytes { bytes in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
            }
            for value in floats {
                if abs(value) > 0.2 {
                    if quiet > 0.05 { sound.append((start ?? 0) + Double(count) / rate) }
                    quiet = 0
                } else {
                    quiet += 1 / rate
                }
                count += 1
            }
        }
        return (picture, sound, try await XCTUnwrap(video.first).load(.timeRange).end.seconds,
                try await XCTUnwrap(audio.first).load(.timeRange).end.seconds)
    }

    private func check(_ cuts: [ClosedRange<Double>], faster: ClosedRange<Double>? = nil, line: UInt = #line) async throws {
        let (take, timeline) = try await recording(cuts, faster: faster)
        let before = try Data(contentsOf: take)
        let out = folder.appendingPathComponent("out.mp4")
        try await RoomEditRender.export(take: take, to: out)
        XCTAssertEqual(try Data(contentsOf: take), before, "the recording", line: line)
        let made = try await onsets(out)
        let slack = Double(timeline.pieces.count) / 30
        // Both tracks are as long as said, to the frame: the file ends on a whole frame or sample, so cuts off the
        // 30 per second grid leave less than a frame over (7.847 s for 7.82 said).
        // After a sped-up part the shared export also leaves some sound past the last picture. Measured over 30 exports
        // of the faster case below (26 Dec 2026), whose cuts are on the grid: picture 5.600 s every time, sound 5.632
        // to 5.693 s (32 to 93 ms more, differing from one export to the next). Over 30 exports of the same cuts
        // without the faster part, both were 7.100 s every time.
        let frame = 1.0 / 30
        if faster == nil {
            XCTAssertEqual(made.pictureLength, timeline.finalDuration, accuracy: frame, "picture length", line: line)
            XCTAssertEqual(made.soundLength, timeline.finalDuration, accuracy: frame, "sound length", line: line)
        } else {
            XCTAssertEqual(made.pictureLength, timeline.finalDuration, accuracy: 0.001, "picture length", line: line)
            XCTAssertGreaterThanOrEqual(made.soundLength, timeline.finalDuration - 0.001, "sound cut short", line: line)
            XCTAssertLessThanOrEqual(made.soundLength, timeline.finalDuration + 0.1, "sound tail", line: line)
        }
        // Each flash that is kept whole comes where the edit says, in the picture and in the sound.
        let expected = flashes.compactMap { flash -> Double? in
            guard timeline.pieces.contains(where: { $0.timelineStart <= flash.lowerBound - 0.01 && $0.timelineEnd >= flash.upperBound })
            else { return nil }
            return timeline.finalTimeClamped(forTimeline: flash.lowerBound)
        }
        XCTAssertGreaterThan(expected.count, 3, line: line)
        for time in expected {
            let seen = made.picture.min { abs($0 - time) < abs($1 - time) } ?? -1
            let heard = made.sound.min { abs($0 - time) < abs($1 - time) } ?? -1
            XCTAssertEqual(seen, time, accuracy: slack, "picture at \(time)", line: line)
            XCTAssertEqual(heard, seen, accuracy: 0.06, "sound against picture at \(time): \(made.picture) \(made.sound)", line: line)
        }
    }

    func testManyCutsKeepSoundWithPicture() async throws {
        try await check([0...0.2, 0.9...1.1, 1.8...2.1, 2.9...3.0, 3.7...4.2, 4.9...4.96, 5.8...6.2, 6.8...6.9, 7.8...8])
    }

    func testTinyCutsAtTheStartMiddleAndEnd() async throws {
        try await check([0...0.06, 2.0...2.06, 7.94...8])
    }

    func testCutsAroundAFasterPart() async throws {
        try await check([0...0.3, 6.0...6.3, 7.7...8], faster: 2...5)
    }
}
