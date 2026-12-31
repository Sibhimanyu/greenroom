//
//  LabWebCopiesTests.swift
//
//  The real encoder on a made-up session (docs/specs/lab-web.md LW4): HEVC layers written by the recorder's own
//  `StageEncoder` with a white flash at a known time, sound files with a beep at a known time. Everything is in a
//  temporary folder.
//
import AVFoundation
import CoreImage
import XCTest

final class LabWebCopiesTests: XCTestCase {
    private var root: URL!
    private var session: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("lab-web-copies-\(UUID().uuidString)")
        session = root.appendingPathComponent("Checkout test - 2026-12-31 10-00")
        try fm.createDirectory(at: session, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: root) }

    // MARK: The made-up session

    private func devices(_ names: [String]) throws {
        let file = LabSessionFile(name: "Checkout test", createdAt: Date(timeIntervalSince1970: 0),
                                  devices: names.enumerated().map { LabSessionDevice(id: "d\($0.offset)", name: $0.element) })
        XCTAssertTrue(LabSessionStore(root: root).save(file, in: session.lastPathComponent))
    }

    private func take(_ name: String = "Take 1") -> URL { LabTakeFiles.takeURL(name: name, in: session) }

    private func stop(_ name: String = "Take 1", seconds: Double) {
        _ = LabEventStore.finish([LabEventRules.simple(.recordingStop, at: Int(seconds * 1000))], for: take(name))
    }

    private func buffer(_ width: Int, _ height: Int, byte: UInt8) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &made)
        let b = made!
        CVPixelBufferLockBaseAddress(b, [])
        let count = CVPixelBufferGetBytesPerRow(b) * height
        let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
        memset(base, Int32(byte), count)
        if byte != 0 { for i in stride(from: 3, to: count, by: 4) { base[i] = 255 } }
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
    }

    /// A layer as the recorder writes it: its zero is the take's, pictures from `from` to `to`, grey with a white
    /// picture from `flash`.
    private func layer(_ device: String, camera: Bool = false, take name: String = "Take 1", width: Int, height: Int,
                       from: Double = 0, to: Double, flash: Double? = nil, grey: UInt8 = 60) async throws {
        let folder = LabTakeFiles.layersFolder(device: device, for: take(name))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = try StageEncoder(output: .file(folder.appendingPathComponent(camera ? LayerStore.cameraAlphaName : LayerStore.screenName)),
                                       size: CGSize(width: width, height: height), frameRate: 30, withAudio: false,
                                       layer: camera ? LayerEncoderRules.camera : LayerEncoderRules.screen)
        let first = 5000.0
        encoder.start(at: CMTime(seconds: first, preferredTimescale: 600_000))
        let plain = buffer(width, height, byte: grey), white = buffer(width, height, byte: 255)
        var n = Int((from * 30).rounded())
        while n < Int((to * 30).rounded()) {
            guard encoder.isReady else { try await Task.sleep(nanoseconds: 1_000_000); continue }
            let flashing = flash.map { n >= Int(($0 * 30).rounded()) && n < Int(($0 * 30).rounded()) + 6 } ?? false
            XCTAssertTrue(encoder.appendVideo(flashing ? white : plain, at: CMTime(seconds: first + Double(n) / 30, preferredTimescale: 600_000)))
            n += 1
        }
        let done = await encoder.finish()
        XCTAssertTrue(done)
    }

    /// A voice file: a 1 kHz beep at `beep` seconds (nil: silence). `from` > 0 leaves the file's start empty.
    @discardableResult
    private func sound(_ file: String, take name: String = "Take 1", seconds: Double, beep: Double?, from: Double = 0) async throws -> URL {
        let folder = LabTakeFiles.voicesFolder(for: take(name))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(file)
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var frame = 0
        let total = Int(((seconds - from) * 48_000).rounded())
        while frame < total {
            guard input.isReadyForMoreMediaData else { try await Task.sleep(nanoseconds: 1_000_000); continue }
            let count = min(4800, total - frame)
            let samples: [Float] = (frame..<frame + count).map { i in
                guard let beep else { return 0 }
                let t = Double(i) / 48_000 + from
                return t >= beep && t < beep + 0.1 ? Float(sin(t * 2 * .pi * 1000)) * 0.8 : 0
            }
            XCTAssertTrue(input.append(TakeVoices.monoBuffer(samples, atFrame: frame)!))
            frame += count
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        if from > 0 { try await shiftLate(url, by: from) }
        return url
    }

    /// Rewrites a voice file so that its track opens with an empty stretch of `from` seconds (the recorder pads with
    /// real silence, so only a file made some other way has one; an .m4a writer would start it at zero).
    private func shiftLate(_ url: URL, by from: Double) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let format = try await track.load(.formatDescriptions).first
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        let shifted = url.deletingPathExtension().appendingPathExtension("mov")
        let writer = try AVAssetWriter(outputURL: shifted, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            var count = 0
            CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
            var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
            CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count)
            for i in timing.indices { timing[i].presentationTimeStamp = timing[i].presentationTimeStamp + CMTime(seconds: from, preferredTimescale: 48_000) }
            var moved: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: count, sampleTimingArray: &timing,
                                                  sampleBufferOut: &moved)
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            XCTAssertTrue(input.append(try XCTUnwrap(moved)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        try fm.removeItem(at: url)
        try fm.moveItem(at: shifted, to: url)
    }

    private func prepare() async throws { try await LabWebCopies().prepare(session: session) { _ in } }

    private func manifest() throws -> LabWebManifest {
        try JSONDecoder().decode(LabWebManifest.self, from: Data(contentsOf: session.appendingPathComponent("lab-web.json")))
    }

    private func path(_ p: String) -> URL { session.appendingPathComponent(p) }

    private func modified(_ p: String) throws -> Date {
        try XCTUnwrap(try fm.attributesOfItem(atPath: path(p).path)[.modificationDate] as? Date)
    }

    private func everyFile() -> [String] {
        (fm.enumerator(atPath: session.path)?.allObjects as? [String] ?? []).sorted()
    }

    // MARK: Looking at what was made

    private struct Picture { var codec: FourCharCode; var width: Int; var height: Int; var seconds: Double; var brightness: [Int]; var times: [Double] }

    private func picture(_ p: String) async throws -> Picture {
        let asset = AVURLAsset(url: path(p))
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let (formats, size, range) = try await track.load(.formatDescriptions, .naturalSize, .timeRange)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 36,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var brightness: [Int] = [], times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let b = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(b, .readOnly)
            let base = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
            brightness.append(Int(base[18 * CVPixelBufferGetBytesPerRowOfPlane(b, 0) + 32]))
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            times.append(CMSampleBufferGetOutputPresentationTimeStamp(sample).seconds)
        }
        return Picture(codec: CMFormatDescriptionGetMediaSubType(try XCTUnwrap(formats.first)), width: Int(size.width), height: Int(size.height),
                       seconds: range.end.seconds, brightness: brightness, times: times)
    }

    private func brightness(_ picture: Picture, at t: Double) -> Int { picture.brightness[Int((t * 30).rounded())] }

    private func flashStart(_ picture: Picture) throws -> Double {
        picture.times[try XCTUnwrap(picture.brightness.firstIndex { $0 > 200 })]
    }

    /// When the first loud sample is, on the file's clock; nil when there is no sound track.
    private func beepStart(_ url: URL) async throws -> Double? {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        while let sample = output.copyNextSampleBuffer() {
            guard let data = CMSampleBufferGetDataBuffer(sample) else { continue }
            var values = [Float](repeating: 0, count: CMBlockBufferGetDataLength(data) / 4)
            values.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            if let i = values.firstIndex(where: { abs($0) > 0.2 }) {
                return CMSampleBufferGetOutputPresentationTimeStamp(sample).seconds + Double(i) / 48_000
            }
        }
        return nil
    }

    private func soundSeconds(_ p: String) async throws -> Double {
        let tracks = try await AVURLAsset(url: path(p)).loadTracks(withMediaType: .audio)
        return try await XCTUnwrap(tracks.first).load(.timeRange).end.seconds
    }

    /// The names of the file's top-level boxes, in order.
    private func boxes(_ p: String) throws -> [String] {
        let data = try Data(contentsOf: path(p))
        var at = 0, names: [String] = []
        while at + 8 <= data.count {
            func number(_ from: Int, _ bytes: Int) -> Int { data[from..<from + bytes].reduce(0) { $0 << 8 | Int($1) } }
            var size = number(at, 4)
            names.append(String(decoding: data[(at + 4)..<(at + 8)], as: UTF8.self))
            if size == 1 { size = number(at + 8, 8) }
            if size < 8 { break }
            at += size
        }
        return names
    }

    // MARK: Tests

    func testTheCopiesAreH264OnTheTakesClock() async throws {
        let mac = "QA-Mac \u{1F389}"
        try devices(["QA/Mac \u{1F389}"])
        // The screen arrives a second late, at a size over 1920.
        try await layer(mac, width: 2560, height: 1440, from: 1, to: 6, flash: 3)
        try await layer(mac, camera: true, width: 1600, height: 900, to: 6, flash: 4)
        try await sound("\(mac) mic.m4a", seconds: 6, beep: 2)
        try await sound("\(mac) sound.m4a", seconds: 6, beep: 2.5)
        try await sound("Control room.m4a", seconds: 6, beep: 1)
        stop(seconds: 6)
        let pointer = LabTakeFiles.pointerURL(device: mac, for: take())
        try Data("{}".utf8).write(to: pointer)
        try Data("\n".utf8).write(to: path("notes.jsonl"))
        print("DEBUG \(LabTakeFiles.pointerURL(device: "This Mac", for: take()).lastPathComponent) / \(pointer.lastPathComponent)")
        let before = try everyFile().map { ($0, try modified($0)) }

        let heard = Heard()
        try await LabWebCopies().prepare(session: session) { heard.add($0) }

        let made = try manifest()
        let text = String(decoding: try Data(contentsOf: path("lab-web.json")), as: UTF8.self)
        print("SAMPLE lab-web.json\n\(text)")
        let take = try XCTUnwrap(made.takes.first), device = try XCTUnwrap(take.devices.first)
        XCTAssertEqual(made.takes.count, 1)
        XCTAssertEqual(take.seconds, 6, accuracy: 0.05)
        XCTAssertEqual(device.screen, "web/Take 1 - QA-Mac.mp4")
        XCTAssertEqual(device.camera, "web/cameras/Take 1 - QA-Mac.mp4")
        XCTAssertEqual(device.data, ["pointer": pointer.lastPathComponent])
        XCTAssertEqual(made.notes, "notes.jsonl")
        XCTAssertEqual(take.log, "Take 1.lab.json")
        XCTAssertNil(take.transcript)
        XCTAssertNil(device.sound, "it is inside the screen's copy")
        for audio in [take.controlRoom, device.mic] {
            let audio = try XCTUnwrap(audio)
            XCTAssertEqual(audio.offset, 0, accuracy: 0.02)
            XCTAssertTrue(fm.fileExists(atPath: path(audio.path).path))
        }

        let screen = try await picture(try XCTUnwrap(device.screen))
        XCTAssertEqual(screen.codec, kCMVideoCodecType_H264)
        XCTAssertEqual([screen.width, screen.height], [1920, 1080])
        XCTAssertEqual(screen.seconds, take.seconds, accuracy: 1.0 / 30)
        XCTAssertEqual(screen.brightness.count, LabWebCopyRules.frameCount(seconds: take.seconds))
        XCTAssertLessThan(brightness(screen, at: 0.5), 25, "black before the screen's first picture")
        XCTAssertGreaterThan(brightness(screen, at: 1.1), 40)
        XCTAssertEqual(try flashStart(screen), 3, accuracy: 1.0 / 30 + 0.001)
        XCTAssertEqual(try boxes(try XCTUnwrap(device.screen)).firstIndex(of: "moov").map { $0 < 2 }, true)

        let camera = try await picture(try XCTUnwrap(device.camera))
        XCTAssertEqual(camera.codec, kCMVideoCodecType_H264)
        XCTAssertEqual([camera.width, camera.height], [1280, 720])
        XCTAssertEqual(camera.seconds, take.seconds, accuracy: 1.0 / 30)
        XCTAssertEqual(try flashStart(camera), 4, accuracy: 1.0 / 30 + 0.001)
        let cameraSound = try await AVURLAsset(url: path(try XCTUnwrap(device.camera))).loadTracks(withMediaType: .audio)
        XCTAssertTrue(cameraSound.isEmpty)

        let beep = try await beepStart(path(try XCTUnwrap(device.screen)))
        XCTAssertEqual(try XCTUnwrap(beep), 2.5, accuracy: 0.02)
        print("SYNC muxed beep error \(((beep ?? 0) - 2.5) * 1000) ms, flash error \((try flashStart(screen) - 3) * 1000) ms")
        let length = try await soundSeconds(try XCTUnwrap(device.screen))
        XCTAssertEqual(length, take.seconds, accuracy: 0.05)

        let thumbnail = try XCTUnwrap(CIImage(contentsOf: path("thumbnail.jpg")))
        XCTAssertEqual(thumbnail.extent.width, 1280)
        for (file, date) in before { XCTAssertEqual(try modified(file), date, "\(file) was touched") }
        XCTAssertEqual(heard.values.last, 1)
        XCTAssertEqual(heard.values, heard.values.sorted())
    }

    func testAgainMakesOnlyWhatChangedAndAHiddenLayerIsTakenOut() async throws {
        try devices(["Mac"])
        try await layer("Mac", width: 640, height: 360, to: 2)
        try await layer("Mac", camera: true, width: 640, height: 360, to: 2)
        stop(seconds: 2)
        try await prepare()
        let screen = "web/Take 1 - Mac.mp4", camera = "web/cameras/Take 1 - Mac.mp4"
        let first = [try modified(screen), try modified(camera), try modified("thumbnail.jpg"), try modified("lab-web.json")]
        try await prepare()
        XCTAssertEqual([try modified(screen), try modified(camera), try modified("thumbnail.jpg"), try modified("lab-web.json")], first)

        let layerFile = LabTakeFiles.layersFolder(device: "Mac", for: take()).appendingPathComponent("screen.mp4")
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: layerFile.path)
        try await prepare()
        XCTAssertNotEqual(try modified(screen), first[0])
        XCTAssertEqual(try modified(camera), first[1])

        var file = try XCTUnwrap(LabSessionStore(root: root).file(in: session.lastPathComponent))
        file.setView(LabTakeView(hideCamera: true), take: "Take 1")
        XCTAssertTrue(LabSessionStore(root: root).save(file, in: session.lastPathComponent))
        try await prepare()
        XCTAssertFalse(fm.fileExists(atPath: path(camera).path))
        XCTAssertNil(try manifest().takes[0].devices[0].camera)
    }

    func testSoundIsListedOnlyWhenNoScreenCopyCarriesIt() async throws {
        try devices(["This Mac"])
        try await layer("This Mac", width: 640, height: 360, to: 2)
        try await sound("This Mac sound.m4a", seconds: 2, beep: 1)
        stop(seconds: 2)
        try await prepare()
        XCTAssertNil(try manifest().takes[0].devices[0].sound)
        let muxed = try await beepStart(path("web/Take 1 - This Mac.mp4"))
        XCTAssertNotNil(muxed)

        var file = try XCTUnwrap(LabSessionStore(root: root).file(in: session.lastPathComponent))
        file.setView(LabTakeView(hideScreen: ["This Mac"]), take: "Take 1")
        XCTAssertTrue(LabSessionStore(root: root).save(file, in: session.lastPathComponent))
        try await prepare()
        let device = try manifest().takes[0].devices[0]
        XCTAssertNil(device.screen)
        XCTAssertEqual(device.sound?.path, "Take 1 voices/This Mac sound.m4a")
    }

    func testWhatAnUploadMustNotSend() throws {
        let mac = "Mac [2] \u{1F389}"
        try devices([mac, "Other"])
        let files = ["Take 1 layers/\(mac)/screen.mp4", "Take 1 layers/\(mac)/camera.mov", "Take 1 layers/\(mac)/layers.json",
                     "Take 1 layers/Other/screen.mp4", "Take 1 layers/Other/camera.mp4", "Take 1 layers/Other/mask.mp4",
                     "Take 11 layers/Other/camera.mov", "web/.lab-web-state.json", "web/cameras/.tmp-1.mp4",
                     "web/Take 1 - Other.mp4", "lab-web.json", "notes.jsonl"]
        for name in files {
            try fm.createDirectory(at: path(name).deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: path(name))
        }
        XCTAssertEqual(LabWebCopies.pathsNotToUpload(session: session), ["web/.lab-web-state.json", "web/cameras/.tmp-1.mp4"])

        var file = try XCTUnwrap(LabSessionStore(root: root).file(in: session.lastPathComponent))
        file.setView(LabTakeView(hideCamera: true, hideScreen: [mac]), take: "Take 1")
        XCTAssertTrue(LabSessionStore(root: root).save(file, in: session.lastPathComponent))
        XCTAssertEqual(LabWebCopies.pathsNotToUpload(session: session), [
            "Take 1 layers/\(mac)/camera.mov", "Take 1 layers/\(mac)/screen.mp4",
            "Take 1 layers/Other/camera.mp4", "Take 1 layers/Other/mask.mp4",
            "web/.lab-web-state.json", "web/cameras/.tmp-1.mp4",
        ])
    }

    func testLateSoundShortLayerSilenceAndAnEmptyCamera() async throws {
        try devices(["Mac"])
        // The screen stops at 2 s of 5; the camera never had a picture; the Mac played nothing.
        try await layer("Mac", width: 640, height: 360, to: 2)
        try await layer("Mac", camera: true, width: 640, height: 360, to: 5, grey: 0)
        let late = try await sound("Mac mic.m4a", seconds: 5, beep: 1.5, from: 0.4)
        // Where the beep is heard when the file is played (the app's player), and so how late the file starts.
        let lateBeep = try await beepStart(late)
        let heardLate = try XCTUnwrap(lateBeep)
        let expected = heardLate - (1.5 - 0.4)
        XCTAssertGreaterThan(expected, 0.3, "the file really starts late")
        try await sound("Mac sound.m4a", seconds: 5, beep: nil)
        stop(seconds: 5)
        try await prepare()
        let device = try manifest().takes[0].devices[0]
        XCTAssertNil(device.camera)
        XCTAssertNil(device.sound)
        let mic = try XCTUnwrap(device.mic)
        XCTAssertEqual(mic.offset, expected, accuracy: 0.02)
        print("SYNC late mic offset error \((mic.offset - expected) * 1000) ms")
        let screen = try await picture(try XCTUnwrap(device.screen))
        XCTAssertEqual(screen.seconds, 5, accuracy: 1.0 / 30)
        XCTAssertEqual([screen.width, screen.height], [640, 360], "never upscaled")
        XCTAssertGreaterThan(brightness(screen, at: 1.9), 40)
        XCTAssertLessThan(brightness(screen, at: 4), 25, "black after the layer's end")
        let tracks = try await AVURLAsset(url: path(try XCTUnwrap(device.screen))).loadTracks(withMediaType: .audio)
        XCTAssertTrue(tracks.isEmpty, "silence is not put in")

        // The same late file as the machine's sound lands where it was.
        try await sound("Mac sound take.m4a", seconds: 5, beep: 1.5, from: 0.4)
        let voices = LabTakeFiles.voicesFolder(for: take())
        try fm.removeItem(at: voices.appendingPathComponent("Mac sound.m4a"))
        try fm.moveItem(at: voices.appendingPathComponent("Mac sound take.m4a"), to: voices.appendingPathComponent("Mac sound.m4a"))
        try await prepare()
        let heardAt = try await beepStart(path("web/Take 1 - Mac.mp4"))
        XCTAssertEqual(try XCTUnwrap(heardAt), heardLate, accuracy: 0.02)
        print("SYNC late sound muxed beep error \(((heardAt ?? 0) - heardLate) * 1000) ms")
    }

    func testAFailedMachineDoesNotLoseTheOthersAndTakesWithoutSidecars() async throws {
        // No `lab-session.json`; Take 1 has a broken screen on one machine, Take 2 has only a voice.
        try await layer("Good", width: 640, height: 360, to: 2)
        try await layer("Bad", width: 640, height: 360, to: 2)
        try Data("not a film".utf8).write(to: LabTakeFiles.layersFolder(device: "Bad", for: take()).appendingPathComponent("screen.mp4"))
        stop(seconds: 2)
        try await sound("Good mic.m4a", take: "Take 2", seconds: 2, beep: 1)
        try fm.createDirectory(at: path("web"), withIntermediateDirectories: true)
        try Data("half".utf8).write(to: path("web/.tmp-left.mp4"))
        do {
            try await prepare()
            XCTFail("the broken machine is reported")
        } catch let error as LabWebCopyError {
            XCTAssertEqual(error.failures.count, 1)
            XCTAssertTrue(error.failures[0].hasPrefix("Take 1, Bad:"), error.failures[0])
        }
        let made = try manifest()
        XCTAssertEqual(made.takes.map(\.no), [1, 2])
        XCTAssertEqual(made.takes[0].devices.map(\.name), ["Good"])
        XCTAssertEqual(made.takes[1].devices.map(\.name), ["Good"])
        XCTAssertNil(made.takes[1].devices[0].screen)
        XCTAssertEqual(made.takes[1].seconds, 2, accuracy: 0.05)
        XCTAssertFalse(everyFile().contains { $0.contains(".tmp-") })
        XCTAssertFalse(fm.fileExists(atPath: path("web/Take 1 - Bad.mp4").path))
    }

    func testCancellingLeavesNothingThatLooksFinished() async throws {
        try devices(["Mac"])
        try await layer("Mac", width: 640, height: 360, to: 1)
        stop(seconds: 600)   // long enough to be caught at work
        let folder = session!
        let started = Heard()
        let task = Task { try await LabWebCopies().prepare(session: folder) { started.add($0) } }
        while !started.values.contains(where: { $0 > 0 }) { try await Task.sleep(nanoseconds: 5_000_000) }
        task.cancel()
        do {
            try await task.value
            XCTFail("it was cancelled")
        } catch is CancellationError {}
        XCTAssertFalse(fm.fileExists(atPath: path("lab-web.json").path))
        XCTAssertFalse(everyFile().contains { $0.hasSuffix(".mp4") && $0.hasPrefix("web/") })
        XCTAssertFalse(everyFile().contains { $0.contains(".tmp-") })
    }
}

private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [Double] = []
    func add(_ value: Double) { lock.lock(); seen.append(value); lock.unlock() }
    var values: [Double] { lock.lock(); defer { lock.unlock() }; return seen }
}
