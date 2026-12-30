import XCTest
import AVFoundation

// plans/rooms/briefs/step19-last.md. Synthetic takes: tones in, the voice files read back.

final class RoomVoicesFromStartTests: XCTestCase {
    private var folder: URL!
    private let queue = DispatchQueue(label: "voices-from-start-test")

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("from-start-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func room() -> TakeVoices {
        let voices = TakeVoices(folder: folder, ownerName: "Sam", ownerUserID: 1, queue: queue,
                                lookup: { _, done in done("Priya") }, log: { _ in }, ownerOnlyIfJoined: true)
        voices.setFirstFrame(100)
        return voices
    }

    /// A tenth of a second of loud sound, interleaved stereo.
    private let tone = [Float](repeating: 0.5, count: 9_600)

    /// Four seconds: you throughout the first and the last, the guest from `guestFrom`.
    private func take(guestFrom: Double?) async -> [VoiceEntry] {
        let voices = room()
        for i in 0..<40 {
            let at = Double(i) / 10
            queue.sync {
                if at < 1 || at >= 3 { voices.add(.owner, stereo: tone, at: 100 + at) }
                if let guestFrom, at >= guestFrom { voices.add(.user(7), stereo: tone, at: 100 + at) }
            }
            try? await Task.sleep(nanoseconds: 2_000_000)   // the name comes back on the queue
        }
        return await voices.finish(totalSeconds: 4)
    }

    private func loudest(_ file: String, _ from: Double, _ to: Double) throws -> Float {
        let audio = try AVAudioFile(forReading: folder.appendingPathComponent(file))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
        let rate = audio.processingFormat.sampleRate
        return samples[Int(from * rate)..<min(Int(to * rate), samples.count)].map(abs).max() ?? 0
    }

    func testAGuestFromTheStartHasTheirFileBesideYours() async throws {
        let entries = await take(guestFrom: 0)
        XCTAssertEqual(entries.count, 2)
        for entry in entries { XCTAssertGreaterThan(try loudest(entry.file, 0.2, 0.8), 0.3, entry.file) }
    }

    func testAGuestAtHalfWayIsAlignedAndYourEarlyWordsSurviveAChangeOfTheVoiceMix() async throws {
        let entries = VoiceLaneOrder.sorted(await take(guestFrom: 2))
        XCTAssertEqual(entries.count, 2)
        let mine = try XCTUnwrap(entries.first { $0.userID == 1 }), theirs = try XCTUnwrap(entries.first { $0.userID == 7 })
        XCTAssertLessThan(try loudest(theirs.file, 0.1, 1.9), 0.02, "silence before they came")
        XCTAssertGreaterThan(try loudest(theirs.file, 2.2, 3.8), 0.3)
        // The guest muted in the editor: the mix is made from the voice files, and yours has what you said first.
        var mix = VoiceMixSettings()
        mix.setMute(true, for: theirs.file)
        XCTAssertEqual(mix.volumes(for: [mine.file, theirs.file]), [1, 0])
        XCTAssertFalse(VoiceLaneOrder.besideRecordingSound(entries))
        XCTAssertGreaterThan(try loudest(mine.file, 0.2, 0.8), 0.3)
    }

    func testWithNoGuestTheTakeIsLeftAsATakeOfYouAlone() async throws {
        let entries = await take(guestFrom: nil)
        XCTAssertTrue(entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "no voices folder at all")
    }

    func testAPhoneAloneDoesNotKeepYourOwnFile() async throws {
        let voices = room()
        queue.sync {
            for i in 0..<10 {
                voices.add(.owner, stereo: tone, at: 100 + Double(i) / 10)
                voices.add(.phoneMic(id: "p", name: "iPhone mic"), stereo: [Float](repeating: 0.5, count: 4_800),
                           at: 100 + Double(i) / 10, downmixed: true)
            }
        }
        let entries = await voices.finish(totalSeconds: 1)
        XCTAssertEqual(entries.map(\.name), ["iPhone mic"])
        XCTAssertEqual(entries.first?.beside, true)
    }

    func testAfterACrashYourOwnFileIsListedOnlyBesideAGuests() {
        let files = [VoiceFileFact(file: "Sam (you).m4a", seconds: 3), VoiceFileFact(file: "Priya.m4a", seconds: 3)]
        let mine = VoiceEntry(name: "Sam (you)", userID: 1, file: "Sam (you).m4a", firstHeardMs: 0, secondsHeard: 0,
                              ifJoined: true)
        let theirs = VoiceEntry(name: "Priya", userID: 7, file: "Priya.m4a", firstHeardMs: 0, secondsHeard: 0, guest: true)
        XCTAssertEqual(VoiceRecovery.entries(files: [files[0]], existing: [], live: [mine]), [])
        let both = VoiceRecovery.entries(files: files, existing: [], live: [mine, theirs])
        XCTAssertEqual(both.map(\.file), ["Sam (you).m4a", "Priya.m4a"])
        XCTAssertNil(both[0].ifJoined)
        XCTAssertNil(both[1].guest)
    }

    // A phone that stops being a camera

    func testAPhoneThatStopsBeingACameraOrLeavesStopsItsMicrophone() {
        let on: Set = ["a", "b"]
        XCTAssertEqual(RoomMute.stillOn(on, usedBefore: ["a"], usedNow: ["a"], here: ["a", "b"]), on)
        XCTAssertEqual(RoomMute.stillOn(on, usedBefore: ["a"], usedNow: [], here: ["a", "b"]), ["b"])
        XCTAssertEqual(RoomMute.stillOn(on, usedBefore: [], usedNow: [], here: ["a"]), ["a"])
    }
}
