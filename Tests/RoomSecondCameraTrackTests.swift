//
//  RoomSecondCameraTrackTests.swift
//  The second camera's microphone as a track of its own, with made-up sound: turned on in the middle, off and on,
//  dropped and back, and a pause all keep it in step with the others. The times are moved by the recorder's own clock,
//  as `SessionRecorder.appendTrack` does it.
//

import AVFoundation
import XCTest

final class RoomSecondCameraTrackTests: XCTestCase {
    private var folder: URL!
    private let queue = DispatchQueue(label: "second-camera-track-test")

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("second-track-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func loud(_ file: String, _ from: Double, _ to: Double) throws -> Float {
        let audio = try AVAudioFile(forReading: folder.appendingPathComponent(file))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
        let rate = audio.processingFormat.sampleRate
        return samples[Int(from * rate)..<min(Int(to * rate), samples.count)].map(abs).max() ?? 0
    }

    func testItsOwnFileStaysInStepThroughOffOnDroppedAndPaused() async throws {
        let phone = TakeVoices.Speaker.phoneMic(id: "guest:abc", name: RoomSecondCameraRules.trackName("iPhone"))
        let voices = TakeVoices(folder: folder, ownerName: "Sam", ownerUserID: 0, queue: queue,
                                lookup: { _, done in done(nil) }, log: { _ in })
        let clock = PauseClock()
        queue.sync {
            voices.besideMicsAreInMix = true
            voices.keepsWaitingBlocks = true
            voices.setFirstFrame(100)
        }
        let stereo = [Float](repeating: 0.5, count: 9_600), mono = [Float](repeating: 0.5, count: 4_800)
        // Host seconds after the first frame, a tenth at a time. The phone: off until 1, on 1-2, off 2-3, on 3-4,
        // dropped 4-5 (nothing comes), back under the same id 5-6. A pause 6-8, then 8-9, which is 6-7 of the file.
        let on: [ClosedRange<Int>] = [10...19, 30...39, 50...89]
        for tenth in 0..<90 {
            let at = 100 + Double(tenth) / 10
            if tenth == 60 { XCTAssertTrue(clock.pause(at: at)) }
            if tenth == 80 { XCTAssertTrue(clock.resume(at: at)) }
            guard let moved = clock.offset(at: at) else { continue }
            queue.sync {
                voices.add(.owner, stereo: stereo, at: at - moved)
                if on.contains(where: { $0.contains(tenth) }) { voices.add(phone, stereo: mono, at: at - moved, downmixed: true) }
            }
        }
        let entries = await voices.finish(totalSeconds: 7)
        let mine = try XCTUnwrap(entries.first { $0.beside == nil })
        let theirs = try XCTUnwrap(entries.first { $0.beside == true })
        XCTAssertEqual(entries.count, 2, "one file for it, not one for each time it came back")
        XCTAssertEqual(theirs.name, "Second camera, iPhone")
        XCTAssertEqual(theirs.file, "Second camera, iPhone.m4a")
        XCTAssertEqual(theirs.inMix, true, "already in the recording's sound, so an edit never plays it on top")
        for file in [mine.file, theirs.file] {
            let length = try AVAudioFile(forReading: folder.appendingPathComponent(file))
            XCTAssertEqual(Double(length.length) / length.processingFormat.sampleRate, 7, accuracy: 0.1, file)
        }
        for (from, to) in [(1.1, 1.9), (3.1, 3.9), (5.1, 5.9), (6.1, 6.9)] {
            XCTAssertGreaterThan(try loud(theirs.file, from, to), 0.3, "heard \(from)-\(to)")
        }
        for (from, to) in [(0.1, 0.9), (2.1, 2.9), (4.1, 4.9)] {
            XCTAssertLessThan(try loud(theirs.file, from, to), 0.02, "silence \(from)-\(to)")
        }
        XCTAssertGreaterThan(try loud(mine.file, 6.1, 6.9), 0.3, "the other track has the same seven seconds")

        // Where a recording lists its separate voices, it has this name.
        let take = folder.deletingLastPathComponent().appendingPathComponent("\(folder.lastPathComponent)-take.mp4")
        let listed = VoiceStore.folder(for: take)
        try FileManager.default.copyItem(at: folder, to: listed)
        defer { try? FileManager.default.removeItem(at: listed) }
        XCTAssertTrue(VoiceStore.load(for: take).contains { $0.name == "Second camera, iPhone" })
    }

    /// A call with more people than there are files: the second camera still has its own. Without a second camera
    /// set, as in the everyday app, all sixteen go to people.
    func testAFullCallCannotPushItIntoTheMixAlone() async throws {
        XCTAssertTrue(RoomSecondCameraRules.trackName("iPhone").hasPrefix(TakeVoices.secondCameraPrefix))
        let tone = [Float](repeating: 0.5, count: 9_600)
        func take(held: Bool, phone: Bool) async -> [VoiceEntry] {
            let dir = folder.appendingPathComponent(UUID().uuidString)
            let voices = TakeVoices(folder: dir, ownerName: "Sam", ownerUserID: 0, queue: queue,
                                    lookup: { id, done in done("Guest \(id)") }, log: { _ in })
            queue.sync {
                voices.holdsSecondCameraPlace = held
                voices.setFirstFrame(100)
                for id in 1...20 { voices.add(.user(UInt32(id)), stereo: tone, at: 100) }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)   // the names come back on the queue
            if phone {
                queue.sync {
                    voices.add(.phoneMic(id: "guest:abc", name: RoomSecondCameraRules.trackName("iPhone")),
                               stereo: tone, at: 100.5)
                }
            }
            return await voices.finish(totalSeconds: 1)
        }
        let everyday = await take(held: false, phone: false)
        XCTAssertEqual(everyday.count, VoiceRules.maxVoices)
        let held = await take(held: true, phone: true)
        XCTAssertEqual(held.count, VoiceRules.maxVoices)
        XCTAssertTrue(held.contains { $0.name == "Second camera, iPhone" })
        let waiting = await take(held: true, phone: false)
        XCTAssertEqual(waiting.count, VoiceRules.maxVoices - 1, "its place is kept until it speaks")
        // Chosen after the people had taken every file: one more, rather than only the mix.
        let late = await take(held: false, phone: true)
        XCTAssertEqual(late.count, VoiceRules.maxVoices + 1)
    }

    /// The phone\u{2019}s sound keeps the time it was played out here, as its picture does: not the later beat that took
    /// it, however far behind the beats have fallen; and a jump in delay stays a gap.
    func testItsSoundIsStampedWhenItCameEvenWhenTheBeatIsLate() {
        let sound = GuestSound()
        var times: [Double] = []
        sound.recordHere = { _, _, time in times.append(time) }
        sound.mark(7, here: true)
        let block = [Int16](repeating: 100, count: GuestLinkRules.blockSamples)
        // Ten blocks, one every 10 ms with a little jitter; the beats stall and run 120 ms behind.
        for n in 0..<10 { sound.heard(7, block, at: 100 + Double(n) * 0.01 + (n % 2 == 0 ? 0.004 : 0)) }
        for n in 0..<10 { sound.beat(at: 100.12 + Double(n) * 0.01) }
        XCTAssertEqual(times.count, 10)
        for (n, time) in times.enumerated() { XCTAssertEqual(time, 100.004 + Double(n) * 0.01, accuracy: 0.0001) }
        // The connection stalls and the sound comes 200 ms later than it would have: that is where it goes.
        times = []
        for n in 0..<3 { sound.heard(7, block, at: 100.3 + Double(n) * 0.01) }
        for n in 0..<3 { sound.beat(at: 100.31 + Double(n) * 0.01) }
        XCTAssertEqual(times.first ?? 0, 100.3, accuracy: 0.0001)
        XCTAssertEqual(times.last ?? 0, 100.32, accuracy: 0.0001)
    }

    func testThePhonesOfferPutsItsSoundAndCameraInOneStream() {
        let offer = ["v=0", "a=group:BUNDLE 0 1 2", "m=audio 9 UDP/TLS/RTP/SAVPF 111", "a=mid:0", "a=msid:- abc",
                     "a=ssrc:5 msid:- abc", "a=ssrc:5 cname:x", "m=video 9 UDP/TLS/RTP/SAVPF 96", "a=mid:1",
                     "m=video 9 UDP/TLS/RTP/SAVPF 96", "a=mid:2", "a=msid:- screen", ""].joined(separator: "\r\n")
        let out = PhoneTiming.oneStream(offer: offer).components(separatedBy: "\r\n")
        XCTAssertTrue(out.contains("a=msid:greenroom-phone abc"))
        XCTAssertTrue(out.contains("a=ssrc:5 msid:greenroom-phone abc"))
        XCTAssertTrue(out.contains("a=ssrc:5 cname:x"))
        XCTAssertEqual(out.firstIndex(of: "a=msid:greenroom-phone phone-video"), out.firstIndex(of: "a=mid:1").map { $0 + 1 })
        XCTAssertTrue(out.contains("a=msid:- screen"), "their shared screen is left alone")
        XCTAssertEqual(out.count, offer.components(separatedBy: "\r\n").count + 1)
    }

    func testOneLineATakeSaysHowLatePictureAndSoundWere() {
        var take = PhoneTiming.Take()
        XCTAssertNil(take.line)
        func sample(_ heard: Double, _ heardCount: Double, _ seen: Double, _ seenCount: Double) -> PhoneTiming.Sample {
            PhoneTiming.Sample(soundDelay: heard, soundCount: heardCount, pictureDelay: seen, pictureCount: seenCount,
                               roundTrip: 0.02, apart: 6)
        }
        take.add(sample(10, 100, 5, 100))
        take.add(sample(14, 200, 11, 200))   // 40 ms of sound, 60 of picture
        // The delay jumps, then a new connection starts its totals again: that step counts for nothing.
        take.add(sample(44, 300, 44, 300))   // 300 and 330
        take.add(sample(1, 10, 1, 10))
        XCTAssertEqual(take.line, "Second camera timing: picture 205 ms late, sound 180 ms late, difference 25 ms, "
                       + "by the phone\u{2019}s clock 6 ms apart.")
    }
}
