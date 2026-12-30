import AVFoundation
import XCTest

/// What the two classes below share. They are two so that their long tests can run side by side.
private enum SecretTake {
    static let area = RoomEditRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)

    static func change(_ kind: RoomEditChange.Kind, _ from: Double, _ to: Double) -> RoomEditChange {
        var out = RoomEditChange(kind: kind, spans: [RoomEditSpan(start: from, end: to)])
        if kind == .hide { out.rect = area }
        if kind == .faster { out.factor = 4 }
        return out
    }

    static func save(_ changes: [RoomEditChange], for take: URL) throws {
        var doc = RoomEditDocument()
        doc.changes = changes
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
    }

    /// How many frames have edges to be made out in the middle of the hidden area.
    static func sharp(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        var luma = [UInt8](repeating: 0, count: width * height)
        let context = CGContext(data: &luma, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let step = max(4, width / 20)
        for y in stride(from: height / 4, to: height * 3 / 4, by: 3) {
            for x in stride(from: width / 4, to: width * 3 / 4 - step, by: 3)
            where abs(Int(luma[y * width + x]) - Int(luma[y * width + x + step])) > 40 {
                return true
            }
        }
        return false
    }

    /// Flat grey, but for a checkerboard in the frames from 1 s up to 2 s.
    /// `words`: instead, a large picture of broad bars all through, as far apart as the letters of a headline.
    static func makeTake(in folder: URL, words: Bool = false) async throws -> URL {
        let url = folder.appendingPathComponent("take.mp4")
        try? FileManager.default.removeItem(at: url)
        let (wide, high) = words ? (1280, 720) : (320, 180)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: wide, AVVideoHeightKey: high])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: wide, kCVPixelBufferHeightKey as String: high])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<120 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let base = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
            let row = CVPixelBufferGetBytesPerRow(buffer!)
            let secret = frame >= 30 && frame < 60
            for y in 0..<high {
                for x in 0..<wide {
                    let v: UInt8 = words ? (x / 48 % 2 == 0 ? 235 : 20) : secret ? ((x / 16 + y / 16) % 2 == 0 ? 235 : 20) : 128
                    for c in 0..<3 { base[y * row + x * 4 + c] = v }
                    base[y * row + x * 4 + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }
}

/// Something on screen from 1 s to 2 s is hidden over exactly that stretch. However the recording is then cut, sped
/// up or cut tall, no frame of the preview, the saved file or a part may show it.
@MainActor final class RoomEditSecretTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditSecretTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func change(_ kind: RoomEditChange.Kind, _ from: Double, _ to: Double) -> RoomEditChange {
        SecretTake.change(kind, from, to)
    }
    private func save(_ changes: [RoomEditChange], for take: URL) throws { try SecretTake.save(changes, for: take) }
    private func makeTake() async throws -> URL { try await SecretTake.makeTake(in: folder) }

    private var edits: [(String, [RoomEditChange])] {
        let hide = change(.hide, 1, 2)
        // As Tidy up leaves them: many small cuts, none of them on a frame.
        let ums = (0..<12).map { change(.remove, 0.013 + Double($0) * 0.071, 0.047 + Double($0) * 0.071) }
        return [
            ("as it is", [hide]),
            ("a cut before", [hide, change(.remove, 0.2, 0.6)]),
            ("a cut inside", [hide, change(.remove, 1.2, 1.5)]),
            ("slivers left at both ends", [hide, change(.remove, 1.03, 1.97)]),
            ("a sliver left at the end", [hide, change(.remove, 0, 1.93)]),
            ("a sliver left at the start", [hide, change(.remove, 1.07, 3)]),
            ("faster", [hide, change(.faster, 0.5, 2.5)]),
            ("faster from inside", [hide, change(.faster, 1.51, 2.7)]),
            ("many small cuts", [hide] + ums),
            ("many small cuts and faster", [hide] + ums + [change(.faster, 0.9, 2.2)]),
        ]
    }

    /// The old editor's zoom over clicks moves the picture under a hidden area.
    func testSomethingHiddenTurnsTheZoomOff() {
        var old = TakeEditDocument()
        old.effects.autoZoom = true
        let without = RoomEditRender.compile(takeDuration: 4, old: old, changes: [change(.faster, 0, 1)])
        XCTAssertTrue(without.effects.autoZoom)
        let with = RoomEditRender.compile(takeDuration: 4, old: old, changes: [change(.hide, 1, 2)])
        XCTAssertFalse(with.effects.autoZoom)
    }

    func testNoFrameShowsWhatWasHidden() async throws {
        let take = try await makeTake()
        // The control: with nothing hidden the check does see it.
        let plain = try await shown(in: take)
        XCTAssertGreaterThan(plain, 20, "the check must see the secret when it is not hidden")
        for (name, changes) in edits {
            try save(changes, for: take)
            let out = folder.appendingPathComponent("out.mp4")
            try await RoomEditRender.export(take: take, to: out)
            let saved = try await shown(in: out)
            XCTAssertEqual(saved, 0, "saved, \(name)")
            let preview = try await shown(in: try await RoomEditRender.playerItem(take: take))
            XCTAssertEqual(preview, 0, "preview, \(name)")
            for tall in [false, true] {
                let part = try await RoomEditRender.partRecipe(take: take, range: 0.9...2.6, words: [], tall: tall)
                try await RoomEditRender.export(recipe: part, take: take, to: out)
                // The tall part is cut from the middle, all of it inside the hidden area across.
                let seen = try await shown(in: out)
                XCTAssertEqual(seen, 0, "part\(tall ? ", tall" : ""), \(name)")
            }
        }
    }

    /// Joined onto another recording, what was hidden in it stays hidden.
    func testSomethingHiddenStaysHiddenWhenItsRecordingIsJoined() async throws {
        let other = try await makeTake()
        try save([change(.hide, 1, 2)], for: other)
        let clip = folder.appendingPathComponent("here-source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: 2, on: [])
        let take = try RoomEditFixtures.take(from: clip, in: folder.appendingPathComponent("here"))
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { _, _, _ in })
        try await RoomEditFixtures.settle(model)
        model.chooseFile = { _, _ in other }
        model.actions.addRecording()
        try await RoomEditFixtures.settle(model)
        let out = folder.appendingPathComponent("joined.mp4")
        try await RoomEditRender.export(take: take, to: out)
        model.close()
        try await RoomEditFixtures.settle(model)
        let seen = try await shown(in: out)
        XCTAssertEqual(seen, 0)
    }

    private func shown(in url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        let context = CIContext()
        var out = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let picture = CIImage(cvPixelBuffer: buffer)
            if let image = context.createCGImage(picture, from: picture.extent), SecretTake.sharp(image) { out += 1 }
        }
        return out
    }

    /// The preview, at every sixtieth of a second.
    private func shown(in item: AVPlayerItem) async throws -> Int {
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.videoComposition = item.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let length = try await item.asset.load(.duration).seconds
        var out = 0
        for tick in 0..<Int(length * 60) {
            let image = try await generator.image(at: CMTime(value: CMTimeValue(tick), timescale: 60)).image
            if SecretTake.sharp(image) { out += 1 }
        }
        return out
    }
}

/// The same promise for large words, which a blur alone would leave readable.
@MainActor final class RoomEditSecretWordsTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditSecretWordsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    /// A blur can be a strong one and still leave large words readable: the hidden area leaves nothing.
    func testLargeWordsCannotBeReadThroughAHiddenArea() async throws {
        let take = try await SecretTake.makeTake(in: folder, words: true)
        try SecretTake.save([SecretTake.change(.hide, 0, 4)], for: take)
        let out = folder.appendingPathComponent("words.mp4")
        try await RoomEditRender.export(take: take, to: out)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        let image = try await generator.image(at: CMTime(seconds: 1.5, preferredTimescale: 600)).image
        let width = image.width, height = image.height
        var luma = [UInt8](repeating: 0, count: width * height)
        let context = CGContext(data: &luma, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Upright bars as far apart as the strokes of a headline: nothing of them may be left.
        let row = (height / 2) * width
        let across = (width / 4..<width * 3 / 4).map { Int(luma[row + $0]) }
        var ripple = 0
        for i in 0..<(across.count - 48) { ripple = max(ripple, abs(across[i] - across[i + 48])) }
        XCTAssertLessThan(ripple, 8)
    }
}
