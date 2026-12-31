import AVFoundation
import XCTest

// plans/rooms/briefs/step18-recording-bugs.md, in its order. Made-up values and folders only.

final class RoomRecordingBugsTests: XCTestCase {

    // 1. A phone's microphone

    func testAPhoneIsHeardInARoomOnlyOnceTheHostTurnsItOn() {
        XCTAssertFalse(RoomMute.hearsPhone(roomIsOpen: true, turnedOn: [], id: "a"), "a room's phone starts off")
        XCTAssertFalse(RoomMute.hearsPhone(roomIsOpen: true, turnedOn: ["b"], id: "a"))
        XCTAssertTrue(RoomMute.hearsPhone(roomIsOpen: true, turnedOn: ["a"], id: "a"))
        XCTAssertTrue(RoomMute.hearsPhone(roomIsOpen: false, turnedOn: [], id: "a"), "the everyday app is as it was")
        XCTAssertEqual(RoomMute.samples([0.5, -0.5], muted: true), [0, 0])
        XCTAssertEqual(RoomMute.samples([0.5, -0.5], muted: false), [0.5, -0.5])
    }

    func testTheRecordingCardListsAPhoneThatIsOnWithItsLevelAndCanTurnItOff() {
        let on = RoomRecordingRules.phone(id: "p", name: "iPhone", level: 0.4, sending: true, muted: false)
        XCTAssertEqual(on.text, "iPhone\u{2019}s microphone")
        XCTAssertEqual(on.level, 0.4)
        XCTAssertEqual(on.turnOffPhone, "p")
        XCTAssertTrue(RoomRecordingRules.phone(id: "p", name: "iPhone", level: nil, sending: false, muted: false).missing)
        let muted = RoomRecordingRules.phone(id: "p", name: "iPhone", level: 0.4, sending: true, muted: true)
        XCTAssertNil(muted.level)
        XCTAssertFalse(muted.missing)
    }

    // 2. Record while a guest is being added

    func testARecordingStartedForAGuestKeepsTheirVoicesAndARoomAloneDoesNot() {
        var facts = SoundRoutes.Facts()
        facts.includeMeetingAudio = true
        facts.saveEachVoice = true
        facts.recordOnly = true
        XCTAssertFalse(SoundRoutes.takePlan(facts).voices)
        facts.recordOnly = false
        facts.meetingLive = true
        XCTAssertTrue(SoundRoutes.takePlan(facts).voices)
        XCTAssertTrue(SoundRoutes.takePlan(facts).meetingAudio)
    }

    // 3. Deleting the open room

    func testDeletingTheOpenRoomSaysWhatItStopsAndWhoItDisconnects() {
        XCTAssertEqual(RoomLibrary.deleteWords(linkStops: false, recordings: 1, stops: true, disconnects: ["Maya"]),
                       "The recording is saved first. Maya will be disconnected. Its recording stays in Recordings.")
        XCTAssertEqual(RoomLibrary.deleteWords(linkStops: false, recordings: 0, disconnects: ["Maya", "Omar"]),
                       "Maya and Omar will be disconnected. The room\u{2019}s name and setup go.")
        XCTAssertEqual(RoomLibrary.deleteWords(linkStops: true, recordings: 0, stops: true),
                       "The recording is saved first. Its room link stops working.")
    }

    // 4. The room a recording was made in

    func testARecordingStaysWithTheRoomItWasStartedIn() {
        var owners = RoomRecordingOwners()
        let a = UUID(), b = UUID()
        XCTAssertEqual(owners.room(for: "Hall - 1", open: a), a)
        XCTAssertEqual(owners.room(for: "Hall - 1", open: b), a, "saved while B is open")
        XCTAssertEqual(owners.room(for: "Studio - 1", open: b), b)
        XCTAssertEqual(RoomRecordingRules.savedElsewhere("Hall"), "Saved in Hall.")
    }

    // 5. One of several recordings in an old shared folder

    func testDeletingOneOfSeveralSaysWhatBecomesOfTheCloudCopy() {
        let take = URL(fileURLWithPath: "/made-up/Old/Greenroom 2.mp4")
        let one = RoomSessions.deleteQuestion(name: "Old", when: "Friday, 9:02", removal: .files([take]), inCloud: true)
        XCTAssertTrue(one.text.hasSuffix("A copy in your cloud stays until you update that copy."))
        let none = RoomSessions.deleteQuestion(name: "Old", when: "Friday, 9:02", removal: .files([take]))
        XCTAssertFalse(none.text.contains("cloud"))
        // What the update does: a file gone from the folder leaves the cloud copy.
        let kept = ShareFile(path: "Greenroom 1.mp4", size: 1, hash: "a")
        let gone = ShareFile(path: "Greenroom 2.mp4", size: 1, hash: "b")
        XCTAssertEqual(ShareDiffRules.plan(uploaded: [kept, gone], current: [kept]).remove, ["Greenroom 2.mp4"])
    }

    func testTheOnlyRecordingSpeaksOfACloudCopyOnlyWhenThereIsOne() {
        let folder = RoomRecordingRemoval.folder(URL(fileURLWithPath: "/made-up/Hall"))
        let none = RoomSessions.deleteQuestion(name: "Hall", when: "Friday, 9:02", removal: folder)
        XCTAssertFalse(none.text.contains("cloud"), none.text)
        let some = RoomSessions.deleteQuestion(name: "Hall", when: "Friday, 9:02", removal: folder, inCloud: true)
        XCTAssertTrue(some.text.hasSuffix("A copy in your cloud stays."), some.text)
    }

    // 6. A full disk

    func testAboutFifteenMinutesAreSeenComingAtTheRecordingsOwnRate() {
        // 60 MB in the first minute: 1 MB a second.
        let minutes = { (free: Int64) in
            StorageEstimateRules.minutesUntilStop(freeBytes: free, stopsAt: 200_000_000, recordedBytes: 60_000_000,
                                                  recordedSeconds: 60)
        }
        XCTAssertEqual(minutes(1_100_000_000), 15)
        XCTAssertEqual(minutes(100_000_000), 0)
        XCTAssertNil(StorageEstimateRules.minutesUntilStop(freeBytes: 1, stopsAt: 0, recordedBytes: 1, recordedSeconds: 5))
        XCTAssertEqual(RoomRecordingRules.nearlyFullWords(15), "Disk space for 15 more minutes")
        XCTAssertEqual(RoomRecordingRules.fullWords,
                       "Recording stopped: this Mac is full. What you recorded is saved. Free up space to record again.")
    }

    /// Save a copy over something that is there: a copy that fails leaves it, and saving a recording over itself
    /// (one file, two spellings) keeps it.
    func testSavingACopyNeverLosesWhatWasThere() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("save-copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let take = home.appendingPathComponent("talk.mp4"), other = home.appendingPathComponent("other.mp4")
        try Data("recording".utf8).write(to: take)
        try Data("older".utf8).write(to: other)
        XCTAssertThrowsError(try RoomSessions.saveCopy(home.appendingPathComponent("gone.mp4"), to: other))
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "older")
        try RoomSessions.saveCopy(take, to: other)
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "recording")
        try RoomSessions.saveCopy(take, to: home.appendingPathComponent("TALK.mp4"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path)
            .filter { $0.lowercased() == "talk.mp4" }.count, 1)
        XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent("TALK.mp4")), Data("recording".utf8))
    }

}

// plans/rooms/briefs/night-1-recording.md, in its order.

final class RoomNightRecordingTests: XCTestCase {

    private func mixed(_ blocks: [(AudioMixer.Source, Float)]) -> [Float] {
        let mixer = AudioMixer()
        var out: [Float] = []
        mixer.onChunk = { out += $0.samples }
        for n in 0..<100 {
            for (source, level) in blocks {
                mixer.add([Float](repeating: level, count: 960), at: 10 + Double(n) * 0.01, from: source)
            }
        }
        mixer.flush()
        return out
    }

    // 1. A phone's voice

    func testAPhoneIsInTheRecordingsSoundByItsOwnLane() {
        let out = mixed([(.microphone, 0.2), (.phone("a"), 0.3)])
        XCTAssertEqual(out.max() ?? 0, 0.5, accuracy: 0.001)
    }

    func testTheSameVoiceOnTwoMicrophonesDoesNotClip() {
        let out = mixed([(.microphone, 0.8), (.phone("a"), 0.8)])
        XCTAssertLessThanOrEqual(out.max() ?? 1, AudioMixer.ceiling + 0.001)
        XCTAssertGreaterThan(out.last ?? 0, 0.8, "one is turned down as the same voice; the other stays")
        XCTAssertEqual(mixed([(.microphone, 0.8), (.meeting, 0.8)]).max() ?? 0, 1, accuracy: 0.001, "without a phone, as before")
    }

    // 2, 3. What the room says

    func testARoomSaysWhatItLost() {
        XCTAssertEqual(RoomTakeRules.guestSoundWords, "Participants\u{2019} voices are not being recorded.")
        XCTAssertEqual(RoomTakeRules.stoppedWords(full: false, saved: true), "Recording stopped. What you recorded is saved.")
        XCTAssertEqual(RoomTakeRules.stoppedWords(full: true, saved: true), RoomRecordingRules.fullWords)
        XCTAssertFalse(RoomTakeRules.stoppedWords(full: false, saved: false).contains("is saved"))
        XCTAssertFalse(RoomTakeRules.stoppedWords(full: true, saved: false).contains("is saved"))
    }

    // 4. The folder

    func testTheFolderIsKeptWhileItsFileIsWritten() {
        XCTAssertTrue(RoomTakeRules.keepsFolderUntilClosed(roomIsOpen: true, recording: true, saving: false))
        XCTAssertTrue(RoomTakeRules.keepsFolderUntilClosed(roomIsOpen: true, recording: false, saving: true))
        XCTAssertFalse(RoomTakeRules.keepsFolderUntilClosed(roomIsOpen: true, recording: false, saving: false))
        XCTAssertFalse(RoomTakeRules.keepsFolderUntilClosed(roomIsOpen: false, recording: true, saving: false))
    }

    // 5. Sleep

    func testAfterWakingTheRoomSaysOnlyWhatDidNotComeBack() {
        XCTAssertNil(RoomTakeRules.wakeWords(camera: true, microphone: true))
        XCTAssertEqual(RoomTakeRules.wakeWords(camera: true, microphone: false),
                       "After your Mac woke, your microphone sends no sound. What was recorded before is kept.")
        XCTAssertNotNil(RoomTakeRules.wakeWords(camera: false, microphone: true))
        XCTAssertNotNil(RoomTakeRules.wakeWords(camera: false, microphone: false))
    }
}

// MARK: One voice on the Mac and a phone

final class RoomDoubledVoiceTests: XCTestCase {
    /// Made-up speech: noise with a little memory, in bursts, so no delay lines it up with another of its kind.
    private func voice(_ seed: UInt64, seconds: Double) -> [Float] {
        var state = seed, last: Float = 0
        return (0..<Int(seconds * 48_000)).map { i in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            last = 0.9 * last + Float(Int32(truncatingIfNeeded: state >> 32)) / Float(Int32.max) * 0.1
            return (i / 9_600) % 3 == 2 ? last * 0.1 : last
        }
    }

    private func mixed(mac: [Float], phone: [Float]) -> [Float] {
        let mixer = AudioMixer()
        var out: [Float] = []
        mixer.onChunk = { out += $0.samples }
        for start in stride(from: 0, to: mac.count - 479, by: 480) {
            let time = 100 + Double(start) / 48_000
            mixer.add(mac[start..<start + 480].flatMap { [$0, $0] }, at: time, from: .microphone)
            mixer.add(phone[start..<start + 480].flatMap { [$0, $0] }, at: time, from: .phone("p"))
        }
        mixer.flush()
        return stride(from: 0, to: out.count, by: 2).map { out[$0] }
    }

    /// The loudness of what is in `out` beyond `from`, after the first second.
    private func rest(_ out: [Float], beyond from: [Float]) -> Float {
        var sum: Float = 0
        for i in 48_000..<min(out.count, from.count) { sum += (out[i] - from[i]) * (out[i] - from[i]) }
        return sum.squareRoot()
    }

    private func size(_ samples: [Float]) -> Float { rest(samples, beyond: [Float](repeating: 0, count: samples.count)) }

    func testADelayedQuieterCopyIsTurnedDown() {
        let mac = voice(1, seconds: 4)
        for delay in [480, 2_400, 6_000] {   // 10, 50 and 125 ms
            let phone = [Float](repeating: 0, count: delay) + mac.dropLast(delay).map { $0 * 0.5 }
            let echo = rest(mixed(mac: mac, phone: phone), beyond: mac)
            print("DOUBLED delay \(delay / 48) ms: second copy \(20 * log10(echo / size(phone))) dB")
            XCTAssertLessThan(echo, size(phone) * 0.3, "delay \(delay)")
        }
    }

    func testTheQuieterOneGoesEvenWhenItIsTheMac() {
        let phone = voice(3, seconds: 4)
        let mac = [Float](repeating: 0, count: 1_440) + phone.dropLast(1_440).map { $0 * 0.4 }
        XCTAssertLessThan(rest(mixed(mac: mac, phone: phone), beyond: phone), size(mac) * 0.3)
    }

    func testTwoDifferentVoicesAreBothKeptWhole() {
        let mac = voice(1, seconds: 4), phone = voice(2, seconds: 4)
        let changed = rest(mixed(mac: mac, phone: phone), beyond: zip(mac, phone).map(+))
        print("DOUBLED two voices: changed by \(20 * log10(max(changed, 1e-9) / size(phone))) dB")
        XCTAssertLessThan(changed, size(phone) * 0.02)
    }
}

// MARK: A phone that is late, and a long silence

final class RoomLateSoundTests: XCTestCase {
    /// How much of a phone's sound, arriving `late` after its stamp, is in the mix beside a Mac that is on time.
    private func kept(late: Double) -> Double {
        let mixer = AudioMixer()
        mixer.waitsForPhones = true        // the recorder sets it when a phone is on
        var heard = 0
        mixer.onChunk = { chunk in for i in stride(from: 0, to: chunk.samples.count, by: 2) where chunk.samples[i] > 0.05 { heard += 1 } }
        var events: [(arrive: Double, time: Double, phone: Bool)] = []
        var last = 0.0
        for n in 0..<300 {
            let t = Double(n) * 0.02
            events.append((t + 0.02, t, false))
            last = max(last, t + 0.02 + late + Double(n % 5) * 0.01)   // up to 40 ms of jitter; a network keeps the order
            events.append((last, t, true))
        }
        for e in events.sorted(by: { $0.arrive < $1.arrive }) {
            mixer.add([Float](repeating: e.phone ? 0.2 : 0, count: 1_920), at: 100 + e.time, from: e.phone ? .phone("p") : .microphone)
        }
        mixer.flush()
        return Double(heard) / 288_000
    }

    func testAPhoneUpToSixHundredMillisecondsLateIsWholeInTheMix() {
        for late in [0.05, 0.15, 0.2, 0.4, 0.6] {
            let share = kept(late: late)
            print("LATE \(Int(late * 1000)) ms: \(share * 100)% of the phone in the mix")
            XCTAssertGreaterThan(share, 0.99, "late \(late)")
        }
    }

    func testWithNoPhoneTheMixWaitsNoLonger() {
        let mixer = AudioMixer()
        var frames = 0
        mixer.onChunk = { frames += $0.frames }
        mixer.add([Float](repeating: 0.1, count: 96_000), at: 100, from: .microphone)
        XCTAssertEqual(frames, 48_000 - Int(AudioMixer.latencyFrames))
    }

    /// Ten minutes with no sound, written by the same queue as the picture: no picture is lost, and both end together.
    func testALongSilenceLosesNoPictureAndBothEndTogether() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("long.mp4")
        let encoder = try StageEncoder(output: .file(url), size: CGSize(width: 320, height: 180), frameRate: 10, withAudio: true)
        encoder.fillsSoundGaps = true
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let frame = try XCTUnwrap(made)
        var offered = 0, slowest = 0.0
        /// `seconds` of picture from `start`, with sound beside it when `sound`.
        func run(_ start: Double, _ seconds: Double, sound: Bool) {
            for n in 0..<Int(seconds * 10) {
                let t = start + Double(n) / 10
                while !encoder.isReady { usleep(1_000) }
                encoder.appendVideo(frame, at: CMTime(value: Int64((t * 48_000).rounded()), timescale: 48_000))
                offered += 1
                if sound, let buffer = AudioMixer.sampleBuffer(samples: [Float](repeating: 0.1, count: 9_600),
                                                               at: CMTime(value: Int64((t * 48_000).rounded()), timescale: 48_000)) {
                    let began = Date()
                    encoder.appendAudio(buffer)
                    slowest = max(slowest, -began.timeIntervalSinceNow)
                }
            }
        }
        run(0, 2, sound: true)
        run(602, 20, sound: true)        // the Mac slept: neither came for ten minutes
        run(622, 300, sound: false)      // the microphone alone stopped
        run(922, 20, sound: true)
        let closed = await encoder.finish()
        XCTAssertTrue(closed)
        print("LONG GAP: \(encoder.framesWritten) of \(offered) frames, slowest sound block \(Int(slowest * 1000)) ms")
        XCTAssertEqual(encoder.framesWritten, offered)
        let asset = AVURLAsset(url: url)
        var ends: [Double] = []
        for type in [AVMediaType.video, .audio] {
            let track = try await asset.loadTracks(withMediaType: type).first
            ends.append(try await XCTUnwrap(track).load(.timeRange).end.seconds)
        }
        print("LONG GAP: picture ends \(ends[0]) s, sound ends \(ends[1]) s")
        XCTAssertEqual(ends[0], ends[1], accuracy: 0.2)
        XCTAssertLessThan(slowest, 0.25)
    }
}

// MARK: An encoder that lacks a property

final class EncoderSupportTests: XCTestCase {
    override func tearDown() { StageEncoder.testEncoderProperties = nil }

    private func writes(layer: LayerEncoderProfile?) async throws -> Int {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let encoder = try StageEncoder(output: .file(url), size: CGSize(width: 320, height: 180), frameRate: 10,
                                       withAudio: false, layer: layer)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        for n in 0..<10 {
            while !encoder.isReady { usleep(1_000) }
            encoder.appendVideo(try XCTUnwrap(made), at: CMTime(value: Int64(n), timescale: 10))
        }
        _ = await encoder.finish()
        return encoder.framesWritten
    }

    func testAPropertyTheEncoderLacksIsLeftOutAndTheFileIsWritten() async throws {
        StageEncoder.testEncoderProperties = { _ in [] }
        let settings: [String: Any] = [AVVideoCompressionPropertiesKey: ["DataRateLimits": [1, 1], "AverageBitRate": 1]]
        let out = try StageEncoder.askingTheEncoder(settings, codec: .hevcWithAlpha, size: CGSize(width: 320, height: 180))
        XCTAssertEqual((out[AVVideoCompressionPropertiesKey] as? [String: Any])?.keys.sorted(), ["AverageBitRate"])
        for layer in [nil, LayerEncoderRules.camera, LayerEncoderRules.screen] {
            let written = try await writes(layer: layer)
            XCTAssertEqual(written, 10)
        }
    }

    func testWithNoEncoderTheLayerFailsAloneAndTheRecordingIsWritten() async throws {
        StageEncoder.testEncoderProperties = { _ in nil }
        XCTAssertThrowsError(try StageEncoder(output: .file(FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")),
                                              size: CGSize(width: 320, height: 180), frameRate: 10, withAudio: false,
                                              layer: LayerEncoderRules.camera))
        let written = try await writes(layer: nil)
        XCTAssertEqual(written, 10)
    }

    /// With the hardware there, nothing is left out.
    func testThisMacsEncodersTakeEverythingAsBefore() throws {
        for codec in [LayerEncoderProfile.Codec.hevcWithAlpha, .hevc, nil] as [LayerEncoderProfile.Codec?] {
            let settings: [String: Any] = [AVVideoCompressionPropertiesKey: ["DataRateLimits": [1, 1]]]
            let out = try StageEncoder.askingTheEncoder(settings, codec: codec, size: CGSize(width: 1_920, height: 1_080))
            XCTAssertNotNil((out[AVVideoCompressionPropertiesKey] as? [String: Any])?["DataRateLimits"], "\(String(describing: codec))")
        }
    }
}

// MARK: A clock set back, and where a recording was saved

final class RoomClockAndFolderTests: XCTestCase {
    func testChecksAndRetriesCountTheMacsOwnSeconds() {
        var check = SteadyInterval()
        XCTAssertTrue(check.due(after: 5, now: 100), "the first is at once")
        XCTAssertFalse(check.due(after: 5, now: 104))
        XCTAssertTrue(check.due(after: 5, now: 105.1))
        XCTAssertEqual(check.since(now: 107), 1.9, accuracy: 0.001)
        check.reset()
        XCTAssertTrue(check.due(after: 5, now: 107))
    }

    /// The disk check and the microphone and clip buffer retries must not read the wall clock again.
    func testNoRecordingTimerReadsTheWallClock() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for (file, names) in [("App/Recording/SessionRecorder.swift", ["diskCheck", "micAttempt", "bufferFailed"]),
                              ("App/Recording/TakeLayers.swift", ["diskCheck"])] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for name in names { XCTAssertTrue(text.contains("var \(name) = SteadyInterval()"), "\(name) in \(file)") }
            XCTAssertFalse(text.contains("timeIntervalSince(lastDiskCheck)"), file)
        }
    }

    func testSavedSaysTheRealFolder() {
        let home = URL(fileURLWithPath: "/Users/x")
        func words(_ path: String) -> String { SessionRunRules.folderWords(URL(fileURLWithPath: path), home: home) }
        XCTAssertEqual(words("/Users/x/Documents/Greenroom/Green - 1/a.mp4"), "Documents/Greenroom")
        XCTAssertEqual(words("/Users/x/Documents/Greenroom Rooms/Weekly - 1/a.mp4"), "Documents/Greenroom Rooms")
        XCTAssertEqual(words("/Volumes/Card/Classes/Weekly - 1/a.mp4"), "/Volumes/Card/Classes")
        XCTAssertEqual(SessionRunRules.savedBody(fileName: "a.mp4", marks: 0, folder: "Movies/Rooms"), "a.mp4 \u{2014} in Movies/Rooms.")
    }
}
