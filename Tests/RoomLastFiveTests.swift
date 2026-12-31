import AVFoundation
import CoreImage
import XCTest

/// "Keep the last 5 minutes" (day 29): the recorder's buffer runs on through recordings, holds nothing said while muted
/// or shown with the camera off, and a saved clip is a recording of its own. Made pictures and made sound only: no
/// camera, no microphone.
@MainActor final class RoomLastFiveTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomLastFiveTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        try FileManager.default.removeItem(at: home)
    }

    private final class Source: StageFrameSource {
        let outputSize = CGSize(width: 640, height: 360)
        let frameRate = 30
        private let sinks = StageSinkList()
        func addSink(_ sink: StageFrameSink) { sinks.add(sink) }
        func removeSink(_ sink: StageFrameSink) { sinks.remove(sink) }
    }

    private static let picture: CVPixelBuffer = {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &made)
        return made!
    }()

    private var source = Source()

    private func armed() -> SessionRecorder {
        let recorder = SessionRecorder(source: source, microphoneUID: nil)
        recorder.bufferKeepsThroughTakes = true
        recorder.keepsSoundTrack = true
        recorder.hasMadeUpMicrophone = true
        recorder.armClipBuffer(seconds: 300)
        return recorder
    }

    private static func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    /// Pictures at 30 a second, in real time, with a tone from the made-up microphone beside them.
    private func run(_ recorder: SessionRecorder, seconds: Double, tone: Double? = nil, phone: Double? = nil) async throws {
        let start = Self.now()
        var tick = 0
        while Self.now() - start < seconds {
            let at = Self.now()
            recorder.stageDidRender(Self.picture, at: CMTime(seconds: at, preferredTimescale: 48_000))
            if let tone { recorder.hearMadeUpMicrophone(Self.tone(tone, at: at)) }
            if let phone { recorder.appendPhoneMix("phone", Self.samples(phone, channels: 1), at: at) }
            tick += 1
            let next = start + Double(tick) / 30
            if next > Self.now() { try await Task.sleep(nanoseconds: UInt64((next - Self.now()) * 1e9)) }
        }
    }

    private static func samples(_ hertz: Double, channels: Int) -> [Float] {
        (0..<1_600).flatMap { i in [Float](repeating: Float(sin(2 * .pi * hertz * Double(i) / 48_000)) * 0.5, count: channels) }
    }

    private static func tone(_ hertz: Double, at time: Double) -> CMSampleBuffer {
        AudioMixer.sampleBuffer(samples: samples(hertz, channels: 2), at: CMTime(seconds: time, preferredTimescale: 48_000))!
    }

    private func save(_ recorder: SessionRecorder, minutes: Int = 5, into name: String = "clip") async throws -> (URL, Double) {
        // The writer hands its last whole second over a moment after the picture.
        try await Task.sleep(nanoseconds: 700_000_000)
        let folder = home.appendingPathComponent(name)
        print("BUFFERED", name, recorder.clipBufferSeconds)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = try await recorder.saveRoomClip(lastSeconds: minutes * 60, into: folder)
        let file = try await RoomClipFile.finish(saved.file, wanted: minutes * 60, covered: saved.seconds, madeAt: Date(),
                                                 reactions: saved.reactions)
        return (file, saved.seconds)
    }

    private func length(_ file: URL) async throws -> Double {
        try await AVURLAsset(url: file).load(.duration).seconds
    }

    /// The sound, one channel, and how strong one tone is in each tenth of a second of it.
    private func strength(of hertz: Double, in file: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: file)
        let track = try await asset.loadTracks(withMediaType: .audio).first
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(track), outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48_000,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var all: [Float] = []
        while let buffer = output.copyNextSampleBuffer(), let data = CMSampleBufferGetDataBuffer(buffer) {
            var piece = [Float](repeating: 0, count: CMBlockBufferGetDataLength(data) / 4)
            piece.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            all += piece
        }
        return stride(from: 0, to: max(0, all.count - 4_800), by: 4_800).map { start in
            var re = 0.0, im = 0.0
            for i in 0..<4_800 {
                let angle = 2 * Double.pi * hertz * Double(i) / 48_000
                re += Double(all[start + i]) * cos(angle)
                im += Double(all[start + i]) * sin(angle)
            }
            return (re * re + im * im).squareRoot() / 2_400
        }
    }

    // MARK: Words said while muted

    func testNothingSaidWhileMutedIsEverInTheBuffer() async throws {
        let recorder = armed()
        let open = 450.0, secret = 3_000.0, phone = 5_010.0
        try await run(recorder, seconds: 2, tone: open)
        recorder.ownerMuted = true
        let mutedAt = Self.now()
        try await run(recorder, seconds: 2, tone: secret, phone: phone)
        recorder.ownerMuted = false
        // A block that was spoken while muted and only now gets its turn, as after a busy disk.
        for step in 0..<10 { recorder.hearMadeUpMicrophone(Self.tone(secret, at: mutedAt + 0.5 + Double(step) / 30)) }
        recorder.appendPhoneMix("phone", Self.samples(phone, channels: 1), at: mutedAt + 0.6)
        try await run(recorder, seconds: 2, tone: open)
        let (file, _) = try await save(recorder)
        let heard = try await strength(of: open, in: file)
        XCTAssertGreaterThan(heard.filter { $0 > 0.2 }.count, 25, "what was said unmuted is there")
        let leaked = try await strength(of: secret, in: file)
        XCTAssertLessThan(leaked.max() ?? 0, 0.02, "a word said while muted is in the buffer")
        let phoneLeaked = try await strength(of: phone, in: file)
        XCTAssertLessThan(phoneLeaked.max() ?? 0, 0.02, "the phone was heard while muted")
        let seconds = try await length(file)
        XCTAssertEqual(seconds, 6, accuracy: 1.5)
        recorder.disarmClipBuffer()
    }

    func testARoomMutedFromTheStartStillKeepsItsPicture() async throws {
        let recorder = armed()
        recorder.ownerMuted = true
        try await run(recorder, seconds: 4)
        let (file, covered) = try await save(recorder)
        // With no sound at all the newest two seconds are still with the writer.
        XCTAssertGreaterThan(covered, 1.5)
        let seconds = try await length(file)
        XCTAssertEqual(seconds, covered, accuracy: 1)
        recorder.disarmClipBuffer()
    }

    // MARK: Across a recording

    func testAClipIsWholeAcrossRecordAndStop() async throws {
        let recorder = armed()
        try await run(recorder, seconds: 2.5, tone: 450)
        try recorder.start(in: home.appendingPathComponent("take"))
        try await run(recorder, seconds: 2.5, tone: 450)
        // As in a room, frames go on while a clip waits for the moment it was asked for.
        let going = Task { try await run(recorder, seconds: 3, tone: 450) }
        let (during, coveredDuring) = try await save(recorder, into: "during")
        try await going.value
        XCTAssertGreaterThan(coveredDuring, 4, "what was before Record is still there")
        _ = await recorder.stop()
        try await run(recorder, seconds: 2, tone: 450)
        let (after, coveredAfter) = try await save(recorder, into: "after")
        XCTAssertGreaterThan(coveredAfter, coveredDuring + 1.5)
        let whole = try await length(after)
        XCTAssertEqual(whole, coveredAfter, accuracy: 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: during.path))
        recorder.disarmClipBuffer()
    }

    func testPausedTimeIsNotKept() async throws {
        let recorder = armed()
        try recorder.start(in: home.appendingPathComponent("take"))
        try await run(recorder, seconds: 2, tone: 450)
        XCTAssertTrue(recorder.pause())
        try await run(recorder, seconds: 3, tone: 3_000)
        XCTAssertTrue(recorder.resume())
        try await run(recorder, seconds: 2, tone: 450)
        _ = await recorder.stop()
        let (file, _) = try await save(recorder)
        let seconds = try await length(file)
        XCTAssertEqual(seconds, 4, accuracy: 1.2)
        // The edge of a pause is a hundredth of a second wide, as in a recording: one tenth may hold a trace of it.
        let paused = try await strength(of: 3_000, in: file)
        XCTAssertLessThan(paused.max() ?? 0, 0.1)
        XCTAssertLessThanOrEqual(paused.filter { $0 > 0.02 }.count, 1)
        recorder.disarmClipBuffer()
    }

    // MARK: Nothing of another room, and nothing with the switch off

    func testARoomClosedAndOpenedAgainHoldsNothingOfTheLast() async throws {
        let recorder = armed()
        try await run(recorder, seconds: 3, tone: 3_000)
        recorder.disarmClipBuffer()
        XCTAssertEqual(recorder.clipBufferSeconds, 0)
        recorder.armClipBuffer(seconds: 300)
        try await run(recorder, seconds: 2, tone: 450)
        let (file, covered) = try await save(recorder)
        XCTAssertLessThan(covered, 3)
        let last = try await strength(of: 3_000, in: file)
        XCTAssertLessThan(last.max() ?? 0, 0.02)
        recorder.disarmClipBuffer()
    }

    func testSwitchedOffNothingIsEncodedAtAll() async throws {
        let recorder = SessionRecorder(source: source, microphoneUID: nil)
        recorder.bufferKeepsThroughTakes = true
        recorder.hasMadeUpMicrophone = true
        try await run(recorder, seconds: 1.5, tone: 450)
        XCTAssertFalse(recorder.isClipBufferArmed)
        XCTAssertEqual(recorder.clipBufferSeconds, 0)
        do {
            _ = try await recorder.saveRoomClip(lastSeconds: 60, into: home)
            XCTFail("there was nothing to save")
        } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path), [])
    }

    // MARK: Saving

    func testMoreAskedThanIsKeptSaysTheRealLength() async throws {
        let recorder = armed()
        try await run(recorder, seconds: 3.5)
        let (file, covered) = try await save(recorder, minutes: 2)
        XCTAssertLessThan(covered, 5)
        XCTAssertEqual(ClipRules.sentence(.keptLast(seconds: Int(covered.rounded()))),
                       "Saved the last \(Int(covered.rounded())) seconds.")
        XCTAssertEqual(RoomClipRules.kept(seconds: 120), "Saved the last 2 minutes. You\u{2019}ll find the clip in Recordings.")
        XCTAssertEqual(RoomClipRules.name(seconds: 40), "Clip, last 40 seconds")
        let seconds = try await length(file)
        XCTAssertEqual(seconds, covered, accuracy: 1)
        recorder.disarmClipBuffer()
    }

    func testTwoClipsAskedAtOnceAreBothWhole() async throws {
        let recorder = armed()
        try await run(recorder, seconds: 3)
        async let one = save(recorder, into: "one")
        async let two = save(recorder, into: "two")
        let (first, second) = try await (one, two)
        XCTAssertNotEqual(first.0.path, second.0.path)
        for file in [first.0, second.0] {
            let seconds = try await length(file)
            XCTAssertGreaterThan(seconds, 0.9)
        }
        recorder.disarmClipBuffer()
    }

    func testADiskThatCannotTakeItLeavesNothingAndKeepsTheBuffer() async throws {
        let recorder = armed()
        try await run(recorder, seconds: 2.5)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: home.path)
        do {
            _ = try await recorder.saveRoomClip(lastSeconds: 60, into: home)
            XCTFail("the folder takes nothing")
        } catch {}
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path), [])
        XCTAssertGreaterThan(recorder.clipBufferSeconds, 0.5)
        recorder.disarmClipBuffer()
    }

    // MARK: The clip in Recordings

    func testTheClipIsARecordingOfItsOwnWithItsReactions() async throws {
        let recorder = armed()
        try await run(recorder, seconds: 2)
        recorder.appendReaction(ReactionLogEntry(id: "1", sender: "Maya", glyph: "\u{1F44F}", time: Date(), positionMs: 0,
                                                 source: ReactionLogRules.call))
        try await run(recorder, seconds: 1.5)
        let (file, _) = try await save(recorder, into: "Hall - 2026-12-29 14-10")
        SessionMetadata.setName(RoomClipRules.name(seconds: 4), for: file)
        XCTAssertTrue(RoomRecordingFolder.isRecording(file))
        let rows = RoomSessions.read(file.deletingLastPathComponent(), isRecording: RoomRecordingFolder.isRecording)
        XCTAssertEqual(rows.map(\.name), ["Clip, last 4 seconds"], "one recording, nothing above it, named by its length")
        let kept = ReactionLogStore.load(for: file)
        XCTAssertEqual(kept.map(\.sender), ["Maya"])
        XCTAssertEqual(Double(kept.first?.positionMs ?? 0), 2_000, accuracy: 900)
        let inside = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        XCTAssertFalse(inside.contains { $0.hasPrefix("Replay ") || $0.hasPrefix("Clip ") }, "\(inside)")
        recorder.disarmClipBuffer()
    }

    // MARK: Camera off

    private final class Upstream: StageFrameSource, StageLayerSource, StageScreenFeed {
        func currentScreen() -> (image: CIImage, seq: UInt64)? { nil }
        func setScreenArrival(_ arrival: (() -> Void)?) {}
        func setScreenFastCapture(_ on: Bool) {}
        let outputSize = CGSize(width: 1920, height: 1080)
        let frameRate = 30
        func addSink(_ sink: StageFrameSink) {}
        func removeSink(_ sink: StageFrameSink) {}
        func addLayerSink(_ sink: StageLayerSink) {}
        func removeLayerSink(_ sink: StageLayerSink) {}
    }

    private func flat(_ color: CIColor) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &made)
        CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080)), to: made!,
                           bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return made!
    }

    /// How much of one picture of the clip is magenta, the colour of the made camera.
    private func magenta(_ picture: CGImage) -> Int {
        var bytes = [UInt8](repeating: 0, count: 160 * 90 * 4)
        let context = CGContext(data: &bytes, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 640,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 160, height: 90))
        return stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] > 180 && bytes[$0 + 1] < 90 && bytes[$0 + 2] > 180 }.count
    }

    func testNothingShownWithTheCameraOffIsEverInTheBuffer() async throws {
        let upstream = Upstream()
        let program = try XCTUnwrap(ProgramCompositor(upstream: upstream))
        defer { program.stop() }
        var facts = RoomFacts()
        facts.mode = .meeting
        facts.faces = RoomFaces(ownerName: "Asha", you: .init(red: 0.8, green: 0.85, blue: 0.7),
                                guest: .init(red: 0.95, green: 0.86, blue: 0.67), ink: .init(red: 0, green: 0.1, blue: 0))
        func apply(cameraOn: Bool) {
            facts.ownerCameraOn = cameraOn
            var configuration = ProgramConfiguration()
            configuration.room = RoomRules.make(RoomReading(), facts)
            program.apply(configuration, shotFade: nil)
            var view = RoomViewChoice()
            view.separate = true
            view.mode = .justMe
            program.setRoomView(view) { _ in }
        }
        let scene = LayerScene(scene: StageScene(), contentRect: nil, cameraRect: nil, screenSize: nil,
                               cameraSize: CGSize(width: 1920, height: 1080), whiteboardMode: false, marksPresent: false,
                               canvas: CGSize(width: 1920, height: 1080))
        let camera = flat(CIColor(red: 1, green: 0, blue: 1, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!)
        let stage = flat(.black)
        let recorder = SessionRecorder(source: program, microphoneUID: nil)
        recorder.bufferKeepsThroughTakes = true
        func feed(seconds: Double, cameraOn: Bool) async throws {
            apply(cameraOn: cameraOn)
            let end = Self.now() + seconds
            while Self.now() < end {
                let time = CMTime(seconds: Self.now(), preferredTimescale: 48_000)
                program.stageDidRender(stage, at: time)
                program.stageDidCompose(StageLayerFrame(time: time, screen: nil, screenSeq: 0, marks: nil,
                                                        camera: cameraOn ? CameraRaw(camera) : nil, cameraPTS: time, mask: nil,
                                                        scene: scene, picture: cameraOn ? .plain(camera) : nil, personMask: nil))
                try await Task.sleep(nanoseconds: 33_000_000)
            }
        }
        // The camera is off when the buffer starts, comes on, and goes off again.
        try await feed(seconds: 0.5, cameraOn: false)
        recorder.armClipBuffer(seconds: 300)
        try await feed(seconds: 2, cameraOn: false)
        try await feed(seconds: 2, cameraOn: true)
        try await feed(seconds: 3.5, cameraOn: false)
        let (file, covered) = try await save(recorder)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var seen: [Int] = []
        for tenth in stride(from: 1, to: Int(covered * 10) - 1, by: 2) {
            let at = CMTime(value: CMTimeValue(tenth), timescale: 10)
            seen.append(magenta(try generator.copyCGImage(at: at, actualTime: nil)))
        }
        // One stretch of camera, about two seconds, with none before it and none after.
        let on = seen.indices.filter { seen[$0] > 100 }
        XCTAssertFalse(on.isEmpty, "\(seen)")
        XCTAssertLessThanOrEqual(on.count, 12, "\(seen)")
        XCTAssertEqual(on, Array((on.first ?? 0)...(on.last ?? 0)), "\(seen)")
        XCTAssertGreaterThan(on.first ?? 0, 6, "\(seen)")
        XCTAssertLessThan((on.last ?? 0), seen.count - 2, "\(seen)")
        XCTAssertEqual(seen.suffix(2).reduce(0, +), 0, "\(seen)")
        recorder.disarmClipBuffer()
    }

    // MARK: The pure parts

    func testAMuteIsKnownByWhenTheSoundWasSpoken() {
        var log = MuteLog()
        XCTAssertFalse(log.muted(from: 10, seconds: 1))
        log.set(true, at: 20)
        log.set(true, at: 21)
        XCTAssertTrue(log.muted(from: 25, seconds: 0.01))
        XCTAssertTrue(log.muted(from: 19.99, seconds: 0.02), "a block that runs into the mute")
        log.set(false, at: 30)
        XCTAssertTrue(log.muted(from: 29, seconds: 0.1), "spoken while muted, heard of later")
        XCTAssertFalse(log.muted(from: 30, seconds: 1))
        XCTAssertFalse(log.muted(from: 18, seconds: 1))
    }

    func testReactionsOlderThanTheClipAreLeftOut() {
        var kept = ClipReactions()
        let entry = { (id: String) in ReactionLogEntry(id: id, sender: "", glyph: "x", time: Date(), positionMs: 0) }
        kept.add(entry("old"), at: 10, window: 300)
        kept.add(entry("new"), at: 290, window: 300)
        XCTAssertEqual(kept.within(end: 300, seconds: 60).map(\.id), ["new"])
        XCTAssertEqual(kept.within(end: 300, seconds: 60).map(\.positionMs), [50_000])
        kept.add(entry("later"), at: 600, window: 300)
        XCTAssertEqual(kept.count, 1, "nothing older than the window is held")
    }

    /// Between recordings a room\u{2019}s buffer takes the mix a recording would, and nobody\u{2019}s own track is opened.
    func testTheBufferHearsTheCallInTheMixAndNowhereElse() {
        var facts = SoundRoutes.Facts()
        facts.meetingLive = true
        facts.includeMeetingAudio = true
        facts.saveEachVoice = true
        facts.feedFlowing = true
        XCTAssertEqual(SoundRoutes.routes(facts)[.meeting], [])
        facts.buffering = true
        XCTAssertEqual(SoundRoutes.routes(facts)[.meeting], [.mixMeeting])
        XCTAssertEqual(SoundRoutes.routes(facts)[.voice], [])
        XCTAssertEqual(SoundRoutes.routes(facts)[.othersShare], [.mixShare])
    }

    /// Every whole minute has its key, and keys somebody saved earlier take the two new ones unless one is taken.
    func testEveryMinuteHasItsKey() {
        XCTAssertEqual(RoomClipRules.lengths, [1, 2, 3, 4, 5])
        XCTAssertEqual([RoomKey.clip1, .clip2, .clip3, .clip4, .clip5].map { RoomShortcutRules.usual($0).glyphs },
                       (1...5).map { "\u{2303}\u{2325}\($0)" })
        XCTAssertFalse(RoomKey.clip3.hasCommandKey || RoomKey.clip4.hasCommandKey)
    }

    /// The switch goes with the room, is on by default, and Describe knows it.
    func testTheRoomKeepsUnlessToldNot() {
        var room = SavedRoom(id: UUID(), name: "Hall")
        XCTAssertNil(room.keepsLastFive)
        XCTAssertEqual(RoomWebCard.make(room).fields["keepsLastFive"], .bool(true))
        room.keepsLastFive = false
        XCTAssertEqual(RoomWebCard.make(room).fields["keepsLastFive"], .bool(false))
        XCTAssertEqual(RoomWebCard.changes(name: nil, fields: ["keepsLastFive": .bool(false)],
                                           in: SavedRoom(id: room.id, name: "Hall")).filter { $0.kind == .keepsLastFive },
                       [.keepsLastFive(false)])
    }
}
