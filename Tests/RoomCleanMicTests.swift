import AVFoundation
import CoreAudio
import XCTest

/// The take's microphone while a shared sound plays aloud (day 30). Made sound only: a "voice", a speaker "leak" that
/// only the plain microphone hears, and a fake voice-processing seat. No device is opened.
final class RoomCleanMicTests: XCTestCase {

    private final class Seat: CleanMicSeat {
        var onTimed: (([Int16], Double?) -> Void)?
        var onLost: () -> Void = {}
        var stopped = false
        var error: Error?
        func start(then: @escaping (Error?) -> Void) { then(error) }
        func stop() { stopped = true }
    }

    private struct Failure: Error {}
    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return state >> 11 }
    }

    private static let base = 1_000.0
    private static let leak: Float = 0.25

    /// The voice at a grid frame: never the same twice running, so any move in time shows.
    private static func voice(_ n: Int) -> Int16 { Int16(truncatingIfNeeded: (n &* 7_919) % 24_001 - 12_000) | 1 }

    /// Host time runs 10 ms a step. The plain microphone's blocks come at once; the cleaned one's in 100 ms pieces,
    /// `lag` after they were spoken, from `starts` after it was asked for.
    private final class World {
        let queue = DispatchQueue(label: "clean.test")
        let mic: RoomCleanMic
        var seats: [Seat] = []
        var asked: [Double] = []
        var clock = 0.0
        var frame = 0
        var speakers = true
        var uid: String? = "a"
        var starts = 1.1, lag = 0.04
        var stalled = false
        var fails = false
        var lines: [String] = []
        /// Everything written, by grid frame.
        var out: [Float] = []
        var next = 0
        var onPiece: (CleanMicSplice.Piece) -> Void = { _ in }
        private var cleanedUpTo = 0

        init() {
            mic = RoomCleanMic(queue: queue)
            mic.runsTimer = false
            mic.now = { [unowned self] in clock }
            mic.loudspeakers = { [unowned self] in speakers }
            mic.microphone = { [unowned self] in uid }
            mic.log = { [unowned self] in lines.append($0) }
            mic.makeSeat = { [unowned self] _ in
                let seat = Seat()
                if fails { seat.error = Failure() }
                seats.append(seat); asked.append(clock); cleanedUpTo = -1
                return seat
            }
            mic.write = { [unowned self] pieces in pieces.forEach(take) }
        }

        private func take(_ piece: CleanMicSplice.Piece) {
            onPiece(piece)
            let at = Int(((piece.time - RoomCleanMicTests.base) * 48_000).rounded())
            XCTAssertEqual(at, next, "a gap or an overlap")
            next = at + piece.samples.count / 2
            out += stride(from: 0, to: piece.samples.count, by: 2).map { piece.samples[$0] }
        }

        func step(_ frames: Int = 480) {
            let time = RoomCleanMicTests.base + Double(frame) / 48_000
            var plain = [Float](repeating: 0, count: frames * 2)
            for i in 0..<frames {
                let v = Float(RoomCleanMicTests.voice(frame + i)) / 32_768 + RoomCleanMicTests.leak
                plain[2 * i] = v; plain[2 * i + 1] = v
            }
            frame += frames
            clock = Double(frame) / 48_000
            queue.sync {
                if !mic.plain((plain, time), frames: frames, at: time) { take(.init(samples: plain, time: time)) }
                mic.tick()
            }
            if let seat = seats.last, !seat.stopped, !stalled, clock - asked.last! >= starts {
                if cleanedUpTo < 0 { cleanedUpTo = frame }
                while cleanedUpTo + 4_800 <= frame - Int(lag * 48_000) {
                    let block = (0..<4_800).map { RoomCleanMicTests.voice(cleanedUpTo + $0) }
                    seat.onTimed?(block, RoomCleanMicTests.base + Double(cleanedUpTo) / 48_000)
                    cleanedUpTo += 4_800
                }
            }
            queue.sync {}
        }

        func run(_ seconds: Double) { for _ in 0..<Int(seconds * 100) { step() } }
        func share(_ on: Bool) { queue.sync { mic.share(on) } }
        func finish() { queue.sync { mic.finish() } }

        /// Every frame written is the voice, the voice with the leak, or (crossfading) between: none lost or moved.
        func check(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(out.count, frame, "not everything was written", file: file, line: line)
            for (n, x) in out.enumerated() {
                let over = x - Float(RoomCleanMicTests.voice(n)) / 32_768
                if over < -0.0005 || over > RoomCleanMicTests.leak + 0.0005 {
                    return XCTFail("frame \(n) is not the voice of its moment (\(over))", file: file, line: line)
                }
            }
        }

        func over(_ seconds: Double) -> Float {
            let n = Int(seconds * 48_000)
            return out[n] - Float(RoomCleanMicTests.voice(n)) / 32_768
        }
    }

    func testWhichOutputsAreLoudspeakers() {
        let builtIn = kAudioDeviceTransportTypeBuiltIn, bluetooth = kAudioDeviceTransportTypeBluetooth
        let jack = RoomOutputRules.code("hdpn"), inside = RoomOutputRules.code("ispk")
        let rows: [(UInt32, UInt32?, String, Bool)] = [
            (builtIn, inside, "MacBook Pro Speakers", true),
            (builtIn, jack, "External Headphones", false),
            (kAudioDeviceTransportTypeHDMI, nil, "DELL", true),
            (kAudioDeviceTransportTypeDisplayPort, nil, "LG", true),
            (kAudioDeviceTransportTypeAirPlay, nil, "Kitchen", true),
            (bluetooth, nil, "Sam\u{2019}s AirPods Pro", false),
            (bluetooth, nil, "WH-1000XM5", false),
            (bluetooth, nil, "JBL Flip", true),
            (kAudioDeviceTransportTypeUSB, nil, "USB Headset", false),
            (kAudioDeviceTransportTypeUSB, nil, "USB Audio Device", true),
            (0, nil, "", true),
        ]
        for (transport, source, name, speakers) in rows {
            XCTAssertEqual(RoomOutputRules.loudspeakers(transport: transport, dataSource: source, name: name), speakers, name)
        }
    }

    func testTheChangeToCleanedAndBackLosesAndMovesNothing() {
        let w = World()
        w.run(1)
        w.share(true)
        w.run(3)
        w.share(false)
        w.run(6)
        w.check()
        XCTAssertEqual(w.over(0.5), Self.leak, accuracy: 0.001, "plain before the share")
        XCTAssertEqual(w.over(1.9), Self.leak, accuracy: 0.001, "plain while voice processing starts")
        XCTAssertEqual(w.over(2.8), 0, accuracy: 0.001, "cleaned")
        XCTAssertEqual(w.over(7.5), 0, accuracy: 0.001, "still cleaned in the hold")
        XCTAssertEqual(w.over(9.5), Self.leak, accuracy: 0.001, "plain again")
        XCTAssertEqual(w.seats.count, 1)
        XCTAssertTrue(w.seats[0].stopped)
        XCTAssertEqual(w.lines, ["The recording\u{2019}s microphone: cleaned (the speakers\u{2019} sound taken out).",
                                 "The recording\u{2019}s microphone: plain: no shared sound."])
    }

    func testManySeedsOfSharingHeadphonesAndStops() {
        for seed in 1...25 {
            var random = Random(state: UInt64(seed))
            let w = World()
            w.starts = Double.random(in: 0.2...1.5, using: &random)
            w.lag = Double.random(in: 0...0.2, using: &random)
            for _ in 0..<12 {
                switch Int.random(in: 0..<6, using: &random) {
                case 0: w.share(true)
                case 1: w.share(false)
                case 2: w.speakers.toggle()
                case 3: w.stalled.toggle()
                case 4: w.finish()
                default: break
                }
                for _ in 0..<Int.random(in: 1...300, using: &random) { w.step(Int.random(in: 100...900, using: &random)) }
            }
            w.finish()
            w.check()
        }
    }

    func testHeadphonesGoBackAtOnceAndOutOfThemIsCleanedAgain() {
        let w = World()
        w.share(true)
        w.run(2)
        w.speakers = false
        w.run(1)
        XCTAssertTrue(w.seats[0].stopped)
        XCTAssertEqual(w.over(2.5), Self.leak, accuracy: 0.001)
        w.speakers = true
        w.run(3)
        w.finish()
        w.check()
        XCTAssertEqual(w.seats.count, 2)
        XCTAssertEqual(w.over(5.5), 0, accuracy: 0.001)
        XCTAssertTrue(w.lines.contains("The recording\u{2019}s microphone: plain: headphones."))
    }

    func testFailingNeverDeliveringAndStallingAllLeaveThePlainOne() {
        for trouble in 0..<4 {
            let w = World()
            w.fails = trouble == 0
            if trouble == 1 { w.stalled = true }
            w.share(true)
            w.run(2)
            if trouble == 2 { w.stalled = true }
            if trouble == 3 { w.queue.sync { w.seats[0].onLost() }; w.queue.sync {} }
            w.run(4)
            w.finish()
            w.check()
            XCTAssertEqual(w.over(5.5), Self.leak, accuracy: 0.001, "trouble \(trouble)")
            XCTAssertTrue(w.seats[0].stopped, "trouble \(trouble)")
            XCTAssertEqual(w.seats.count, 1, "not asked over and over")
            XCTAssertEqual(w.lines.filter { $0.contains("could not") }.count, 1, "trouble \(trouble)")
        }
    }

    func testAnotherMicrophoneOrNoneLetsGoAtOnce() {
        let w = World()
        w.share(true)
        w.run(2)
        w.queue.sync { w.mic.microphoneChanged() }
        XCTAssertTrue(w.seats[0].stopped)
        w.uid = "b"
        w.run(3)
        XCTAssertEqual(w.seats.count, 2)
        w.uid = nil
        w.run(1)
        XCTAssertTrue(w.seats[1].stopped)
        w.check()
    }

    func testInTheMixNothingIsLostAtAChange() {
        let w = World()
        let mixer = AudioMixer()
        var mixed: [Float] = []
        mixer.onChunk = { chunk in mixed += stride(from: 0, to: chunk.samples.count, by: 2).map { chunk.samples[$0] } }
        mixer.waitsForPhones = true   // as a room's
        w.onPiece = { mixer.add($0.samples, at: $0.time, from: .microphone) }
        w.run(1)
        w.share(true)
        w.run(3)
        w.speakers = false
        w.run(1)
        w.speakers = true
        w.run(3)
        w.share(false)
        w.run(6)
        w.finish()
        mixer.flush()
        w.check()
        XCTAssertGreaterThanOrEqual(mixed.count, w.out.count)
        XCTAssertEqual(mixer.rejectedBlocks + mixer.restarts, 0)
        let apart = zip(mixed, w.out).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThan(apart, 0.0001, "the mix is not what was written")
    }

    // MARK: Your voice file

    private final class Source: StageFrameSource {
        let outputSize = CGSize(width: 640, height: 360)
        let frameRate = 30
        private let sinks = StageSinkList()
        func addSink(_ sink: StageFrameSink) { sinks.add(sink) }
        func removeSink(_ sink: StageFrameSink) { sinks.remove(sink) }
    }

    private static func tone(_ hertz: Double, _ level: Float, from: Int, count: Int) -> [Float] {
        (0..<count).map { Float(sin(2 * .pi * hertz * Double(from + $0) / 48_000)) * level }
    }

    private func strength(of hertz: Double, in file: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: file)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first), outputSettings: [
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

    /// A real take, alone with your own shared sound: your file is kept, and in it and in the recording the voice runs
    /// on unbroken while the speakers' sound goes away.
    @MainActor func testATakeAloneWithYourSharedSoundKeepsYourCleanedVoice() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomCleanMicTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = Source()
        let recorder = SessionRecorder(source: source, microphoneUID: nil)
        recorder.keepsSoundTrack = true
        recorder.hasMadeUpMicrophone = true
        recorder.recordsVoices = true
        recorder.recordsOwnerFromStart = true
        recorder.recordsOwnShareTrack = true
        recorder.voiceOwnerName = "Sam"
        let seat = Seat()
        recorder.cleanMic.makeSeat = { _ in seat }
        recorder.cleanMic.loudspeakers = { true }
        try recorder.start(in: home)
        recorder.sharedSoundInTake = true

        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &made)
        let picture = try XCTUnwrap(made)
        let start = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        var block = 0, cleaned = 0
        while block < 500 {   // 10 ms each
            let at = start + Double(block) / 100
            let wait = at - CMClockGetTime(CMClockGetHostTimeClock()).seconds
            if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
            if block % 3 == 0 { recorder.stageDidRender(picture, at: CMTime(seconds: at, preferredTimescale: 48_000)) }
            let voice = Self.tone(440, 0.3, from: block * 480, count: 480)
            let leak = Self.tone(1_500, 0.3, from: block * 480, count: 480)
            let plain = zip(voice, leak).flatMap { [$0 + $1, $0 + $1] }
            recorder.hearMadeUpMicrophone(try XCTUnwrap(AudioMixer.sampleBuffer(
                samples: plain, at: CMTime(value: Int64((at * 48_000).rounded()), timescale: 48_000))))
            if block % 10 == 0 { recorder.appendTrack(.ownSharedSound, plain, at: at) }
            block += 1
            // Voice processing takes 1.1 s, then hands over 100 ms at a time.
            if block > 110, block % 10 == 0 {
                if cleaned == 0 { cleaned = block - 10 }
                while cleaned + 10 <= block {
                    let samples = Self.tone(440, 0.3, from: cleaned * 480, count: 4_800).map { Int16($0 * 32_767) }
                    seat.onTimed?(samples, start + Double(cleaned) / 100)
                    cleaned += 10
                }
            }
        }
        let url = try XCTUnwrap(recorder.recordingURL)
        _ = await recorder.stop()

        let folder = VoiceStore.folder(for: url)
        let yours = folder.appendingPathComponent("Sam (you).m4a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: yours.path), "your voice file goes with your shared sound")
        for file in [url, yours] {
            let voice = try await strength(of: 440, in: file)
            let leak = try await strength(of: 1_500, in: file)
            XCTAssertGreaterThan(voice.count, 40)
            XCTAssertGreaterThan(voice.dropFirst(2).dropLast(3).min() ?? 0, 0.2, "the voice broke in \(file.lastPathComponent)")
            XCTAssertGreaterThan(leak[5], 0.2, "plain while it starts")
            XCTAssertLessThan(leak[25..<45].max() ?? 1, 0.03, "the speakers\u{2019} sound is out of \(file.lastPathComponent)")
        }
    }

    /// After a crash the answer is the same: the list the take kept says your shared sound was there.
    func testAfterACrashYourFileStaysBesideYourSharedSound() {
        var you = VoiceEntry(name: "Sam", userID: 0, file: "Sam (you).m4a", firstHeardMs: 0, secondsHeard: 0, ifJoined: true)
        var shared = VoiceEntry(name: "Shared sound - You", userID: 0, file: "Shared sound - You.m4a", firstHeardMs: 0, secondsHeard: 0)
        shared.guest = true
        you.guest = nil
        let files = [VoiceFileFact(file: you.file, seconds: 3), VoiceFileFact(file: shared.file, seconds: 3)]
        XCTAssertEqual(VoiceRecovery.entries(files: files, existing: [], live: [you, shared]).map(\.file),
                       [you.file, shared.file])
    }
}
