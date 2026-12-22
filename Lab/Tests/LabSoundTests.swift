//
//  LabSoundTests.swift
//
//  The tester Mac's own sound as a track of its own: stereo from the wire, a "<Device> sound" file on the take clock
//  (padded before, between and after, and nothing from a pause), beside the control room's voice. Synthetic PCM.
//
import AVFoundation
import XCTest

final class LabSoundTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-sound-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func tone(frames: Int, left: Float, right: Float) -> [Float] {
        (0..<frames).flatMap { i -> [Float] in
            let v = Float(sin(Double(i) * 2 * .pi * 440 / 48_000))
            return [v * left, v * right]
        }
    }

    private func peak(_ samples: ArraySlice<Float>) -> Float { samples.map(abs).max() ?? 0 }

    func testStereoSurvivesTheWire() throws {
        let encoder = try XCTUnwrap(OpusEncoder(bitRate: 96_000, channels: 2))
        let ingest = LabSoundIngest()
        var out: [Float] = []
        ingest.onBlock = { out += $0.samples }
        ingest.configure(WifiCamWire.AudioConfig(codec: "opus", rate: 48_000, channels: 2))
        for i in 0..<10 {
            let packet = try XCTUnwrap(encoder.encode(tone(frames: 960, left: 0.5, right: 0)))
            ingest.submit(WifiCamWire.FrameHeader(kind: .opus, timestampMicros: UInt64(1_000_000 + i * 20_000)), packet)
        }
        XCTAssertGreaterThan(out.count, 960 * 2 * 8)
        let left = stride(from: 1920, to: out.count, by: 2).map { out[$0] }, right = stride(from: 1921, to: out.count, by: 2).map { out[$0] }
        XCTAssertGreaterThan(peak(left[...]), 0.3)
        XCTAssertLessThan(peak(right[...]), 0.1, "the right side stays quiet")
    }

    func testAudibleSpansAndMono() {
        XCTAssertEqual(LabSoundRules.mono([1, 0, 0.5, 0.5]), [0.5, 0.5])
        var mono = [Float](repeating: 0, count: 48_000 * 3)
        for i in 48_000..<96_000 { mono[i] = 0.2 }
        let spans = LabSoundRules.audibleSpans(mono: mono)
        XCTAssertEqual(spans.map(\.start), [1000])
        XCTAssertEqual(spans.map(\.end), [2000])
    }

    func testListeningCoversTheVoiceAndTheSound() {
        XCTAssertNotEqual(LabMonitorMix.soundKey("d1"), "d1")
        XCTAssertLessThanOrEqual(LabTakeFiles.soundVoiceName(device: String(repeating: "a", count: 36) + " (2)").count, 40)
        XCTAssertNotEqual(LabTakeFiles.soundVoiceFile(device: String(repeating: "a", count: 40)),
                          LabTakeFiles.micVoiceFile(device: String(repeating: "a", count: 40)))
    }

    /// A take with a talk press, a tester's sound and a pause: two separate files of the take's length, each with its sound
    /// where it happened. The talk voice is never fed to the sound file.
    func testATakeKeepsTheMacSoundAndTheControlRoomAsSeparateTracks() async throws {
        let clock = LabTakeClock()
        // The times below are ahead of now, so the recorder's own padding tick never gets in front of them.
        let start = LabTakeClock.hostNow()
        clock.begin(at: start)
        let device = LabRecordedDevice(id: "d1", name: "Lab-01", folderName: "Lab-01")
        let recorder = LabRecorder(session: dir, takeName: "Take 1", devices: [device], clock: clock, freeBytes: { 100_000_000_000 })
        recorder.start()
        // Sound from 1.0 s to 1.5 s; then a pause from 2 s to 3 s (what plays in it is dropped); talk at 3.2 s (file time 2.2).
        // Paced a little, as blocks arrive from a device: a writer takes them only when it is ready.
        for i in 0..<25 {
            recorder.sound(LabSoundBlock(samples: tone(frames: 960, left: 0.5, right: 0.25), hostStart: start + 1 + Double(i) * 0.02), device: "d1")
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        clock.pause(at: start + 2)
        recorder.sound(LabSoundBlock(samples: tone(frames: 960, left: 0.9, right: 0.9), hostStart: start + 2.5), device: "d1")
        clock.resume(at: start + 3)
        for i in 0..<25 {
            recorder.controlRoomAudio((0..<960).map { _ in 0.4 }, hostStart: start + 3.2 + Double(i) * 0.02)
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let result = await recorder.stop(at: start + 4)

        XCTAssertEqual(Set(result.voices.map(\.file)), ["Control room.m4a", "Lab-01 sound.m4a"])
        let folder = LabTakeFiles.voicesFolder(for: recorder.takeURL)
        let listed = try JSONDecoder().decode([VoiceEntry].self, from: Data(contentsOf: VoiceStore.listURL(in: folder)))
        XCTAssertEqual(Set(listed.map(\.name)), ["Control room", "Lab-01 sound"])

        let sound = folder.appendingPathComponent("Lab-01 sound.m4a")
        let tracks = try await AVURLAsset(url: sound).loadTracks(withMediaType: .audio)
        let format = try await XCTUnwrap(tracks.first).load(.formatDescriptions).first
        XCTAssertEqual(format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }, 2)

        let mac = await LabSpeechAnalyzer.samples(of: sound)
        let room = await LabSpeechAnalyzer.samples(of: folder.appendingPathComponent("Control room.m4a"))
        func at(_ s: [Float], _ from: Double, _ to: Double) -> Float { peak(s[Int(from * 48_000)..<min(s.count, Int(to * 48_000))]) }
        XCTAssertEqual(Double(mac.count) / 48_000, 3, accuracy: 0.1, "the take is 4 s less the 1 s pause")
        XCTAssertLessThan(at(mac, 0, 0.9), 0.02, "padded before the first sound")
        XCTAssertGreaterThan(at(mac, 1.05, 1.45), 0.2)
        XCTAssertLessThan(at(mac, 1.6, 2.9), 0.02, "the pause's sound is dropped, and the talk voice is not here")
        XCTAssertGreaterThan(at(room, 2.25, 2.65), 0.2, "the observer's voice has its own track")
        XCTAssertLessThan(at(room, 0, 2.1), 0.02)

        let contents = LabTakeLoader.load(takeName: "Take 1", in: dir, deviceFolders: ["Lab-01"])
        XCTAssertEqual(contents.devices.first?.soundFile?.lastPathComponent, "Lab-01 sound.m4a")
        XCTAssertNotNil(contents.controlRoomVoice)
    }
}
