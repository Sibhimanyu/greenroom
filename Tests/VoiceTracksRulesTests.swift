import XCTest

/// The editor's voice rules: volumes, alignment ranges, saved settings,
/// fallback line and waveform buckets. Pure arithmetic, no audio files.
final class VoiceTracksRulesTests: XCTestCase {
    private let files = ["Sam (you).m4a", "Priya.m4a", "Lena.m4a"]

    private func settings(_ edit: (inout VoiceMixSettings) -> Void) -> VoiceMixSettings {
        var s = VoiceMixSettings()
        edit(&s)
        return s
    }

    // MARK: R2 volumes

    func testDefaultsPlayEveryoneAtFull() {
        // Spec: editor-voice-tracks R2.6
        XCTAssertEqual(VoiceMixSettings().volumes(for: files), [1, 1, 1])
    }

    func testVolumeIsTheSliderAsAFactorAndClamped() {
        // Spec: editor-voice-tracks R2.1
        let s = settings {
            $0.setVolume(0.5, for: files[0])
            $0.setVolume(1.5, for: files[1])
            $0.setVolume(9, for: files[2])
        }
        XCTAssertEqual(s.volumes(for: files), [0.5, 1.5, 2])
        XCTAssertEqual(settings { $0.setVolume(-1, for: files[0]) }.volumes(for: files)[0], 0)
    }

    func testMuteSilencesWhateverTheSlider() {
        // Spec: editor-voice-tracks R2.2
        let s = settings { $0.setVolume(1.8, for: files[1]); $0.setMute(true, for: files[1]) }
        XCTAssertEqual(s.volumes(for: files), [1, 0, 1])
    }

    func testSoloSilencesEveryoneElse() {
        // Spec: editor-voice-tracks R2.3
        let s = settings { $0.setSolo(true, for: files[1]); $0.setVolume(0.7, for: files[1]) }
        XCTAssertEqual(s.volumes(for: files), [0, 0.7, 0])
    }

    func testSeveralSolosAreAllHeard() {
        // Spec: editor-voice-tracks R2.3
        let s = settings {
            $0.setSolo(true, for: files[0])
            $0.setSolo(true, for: files[2])
            $0.setVolume(1.2, for: files[2])
        }
        XCTAssertEqual(s.volumes(for: files), [1, 0, 1.2])
    }

    func testSoloOnOneVoiceKeepsAnotherLanesMuteMeaningSilent() {
        // Spec: editor-voice-tracks R2.3
        let s = settings { $0.setMute(true, for: files[2]); $0.setSolo(true, for: files[1]) }
        XCTAssertEqual(s.volumes(for: files), [0, 1, 0])
    }

    func testMutedAndSoloedIsSilent() {
        // Spec: editor-voice-tracks R2.4 (set directly, as an old file could hold it)
        var s = VoiceMixSettings()
        s.lanes[files[1]] = VoiceLaneSetting(mute: true, solo: true, volume: 1)
        XCTAssertEqual(s.volumes(for: files), [0, 0, 0])
    }

    func testSettingSoloClearsMuteAndTheOtherWayRound() {
        // Spec: editor-voice-tracks R2.5
        var s = VoiceMixSettings()
        s.setMute(true, for: files[0])
        s.setSolo(true, for: files[0])
        XCTAssertEqual(s.lane(files[0]), VoiceLaneSetting(mute: false, solo: true, volume: 1))
        s.setMute(true, for: files[0])
        XCTAssertEqual(s.lane(files[0]), VoiceLaneSetting(mute: true, solo: false, volume: 1))
        // Switching one off leaves the other alone.
        s.setSolo(false, for: files[0])
        XCTAssertTrue(s.lane(files[0]).mute)
    }

    // MARK: R4 alignment

    func testIdentityWhenVideoStartsAtZero() {
        // Spec: editor-voice-tracks R4.4
        let plan = VoiceAlignment.plan(pieceStart: 12, pieceDuration: 5, videoStart: 0, voiceDuration: 60)
        XCTAssertEqual(plan, VoiceInsert(lead: 0, sourceStart: 12, duration: 5))
    }

    func testVideoStartingLaterShiftsTheVoiceRead() {
        // Spec: editor-voice-tracks R4.1
        let plan = VoiceAlignment.plan(pieceStart: 12, pieceDuration: 5, videoStart: 0.5, voiceDuration: 60)
        XCTAssertEqual(plan?.sourceStart ?? -1, 11.5, accuracy: 1e-9)
        XCTAssertEqual(plan?.lead ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(plan?.duration ?? -1, 5, accuracy: 1e-9)
    }

    func testPieceBeforeTheVoiceFileBeginsStartsWithSilence() {
        // Spec: editor-voice-tracks R4.2
        let plan = VoiceAlignment.plan(pieceStart: 0.2, pieceDuration: 3, videoStart: 0.5, voiceDuration: 60)
        XCTAssertEqual(plan?.lead ?? -1, 0.3, accuracy: 1e-9)
        XCTAssertEqual(plan?.sourceStart ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(plan?.duration ?? -1, 2.7, accuracy: 1e-9)
    }

    func testPieceEntirelyBeforeTheVoiceFileHasNothing() {
        // Spec: editor-voice-tracks R4.2
        XCTAssertNil(VoiceAlignment.plan(pieceStart: 0, pieceDuration: 0.3, videoStart: 0.5, voiceDuration: 60))
    }

    func testShortVoiceFilePlaysWhatItHas() {
        // Spec: editor-voice-tracks R4.3
        let plan = VoiceAlignment.plan(pieceStart: 8, pieceDuration: 5, videoStart: 0, voiceDuration: 10)
        XCTAssertEqual(plan?.duration ?? -1, 2, accuracy: 1e-9)
        XCTAssertNil(VoiceAlignment.plan(pieceStart: 10, pieceDuration: 5, videoStart: 0, voiceDuration: 10))
    }

    func testLongVoiceFileNeverLengthensThePiece() {
        // Spec: editor-voice-tracks R4.3
        let plan = VoiceAlignment.plan(pieceStart: 0, pieceDuration: 4, videoStart: 0, voiceDuration: 400)
        XCTAssertEqual(plan?.duration ?? -1, 4, accuracy: 1e-9)
    }

    func testEveryPieceMapsToTheSameSourceRangeForEveryVoice() {
        // Spec: editor-voice-tracks R3.2
        // Pieces of one edit (a cut from 4 to 6 in a 10 s take): both voices get the same plan.
        let pieces: [(Double, Double)] = [(0, 4), (6, 4)]
        for voiceLength in [10.0, 10.0] {
            let plans = pieces.map { VoiceAlignment.plan(pieceStart: $0.0, pieceDuration: $0.1,
                                                         videoStart: 0, voiceDuration: voiceLength) }
            XCTAssertEqual(plans.map { $0?.sourceStart }, [0, 6])
            XCTAssertEqual(plans.map { $0?.duration }, [4, 4])
        }
    }

    // MARK: R5 saved settings

    func testSettingsEncodeAndDecodeToTheSameValues() throws {
        // Spec: editor-voice-tracks R5.1
        let s = settings {
            $0.useSeparate = false
            $0.setMute(true, for: files[1])
            $0.setSolo(true, for: files[2])
            $0.setVolume(1.35, for: files[0])
        }
        let data = try XCTUnwrap(VoiceMixStore.encode(s))
        XCTAssertEqual(VoiceMixStore.decode(data), s)
    }

    func testSavingAndLoadingThroughTheVoicesFolder() throws {
        // Spec: editor-voice-tracks R5.1, R5.4
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = settings { $0.setVolume(0.4, for: files[0]) }
        XCTAssertTrue(VoiceMixStore.save(s, in: folder))
        XCTAssertEqual(VoiceMixStore.load(in: folder), s)
        XCTAssertEqual(VoiceMixStore.url(in: folder).lastPathComponent, "editor-mix.json")
    }

    func testCorruptOrMissingFileMeansDefaults() throws {
        // Spec: editor-voice-tracks R5.3
        XCTAssertNil(VoiceMixStore.decode(Data("{nope".utf8)))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(VoiceMixStore.load(in: folder), VoiceMixSettings())
        try Data("garbage".utf8).write(to: VoiceMixStore.url(in: folder))
        XCTAssertEqual(VoiceMixStore.load(in: folder), VoiceMixSettings())
    }

    func testUnknownPeopleAreDroppedAndNewOnesGetDefaults() {
        // Spec: editor-voice-tracks R5.2
        var s = settings { $0.setMute(true, for: "Gone.m4a"); $0.setMute(true, for: files[1]) }
        s.prune(to: files)
        XCTAssertNil(s.lanes["Gone.m4a"])
        XCTAssertEqual(s.volumes(for: files), [1, 0, 1])
        XCTAssertEqual(s.lane("New.m4a"), VoiceLaneSetting())
    }

    func testDefaultSettingsAreOnWithFullVolume() {
        // Spec: editor-voice-tracks R1.2, R1.3
        XCTAssertTrue(VoiceMixSettings().useSeparate)
        XCTAssertEqual(VoiceLaneSetting().volume, 1)
    }

    // MARK: R1.3 order

    func testOwnerComesFirstOthersKeepTheirOrder() {
        // Spec: editor-voice-tracks R1.3
        func entry(_ name: String) -> VoiceEntry {
            VoiceEntry(name: name, userID: 1, file: "\(name).m4a", firstHeardMs: 0, secondsHeard: 1)
        }
        let sorted = VoiceLaneOrder.sorted([entry("Priya"), entry("Sam (you)"), entry("Lena")])
        XCTAssertEqual(sorted.map(\.name), ["Sam (you)", "Priya", "Lena"])
    }

    // MARK: R7 fallback

    func testNothingListedMeansNoSection() {
        // Spec: editor-voice-tracks R7.2
        XCTAssertEqual(VoiceAvailability.decide(listed: 0, missing: 0, unreadable: 0), .none)
    }

    func testAllPresentAndReadableIsUsable() {
        // Spec: editor-voice-tracks R1.1
        XCTAssertEqual(VoiceAvailability.decide(listed: 3, missing: 0, unreadable: 0), .usable)
    }

    func testAnyMissingOrUnreadableFallsBackWithOneLine() {
        // Spec: editor-voice-tracks R7.1, R7.4
        XCTAssertEqual(VoiceAvailability.decide(listed: 3, missing: 1, unreadable: 0),
                       .fallback("One voice file is missing, so the recording's own sound is used."))
        XCTAssertEqual(VoiceAvailability.decide(listed: 3, missing: 2, unreadable: 0),
                       .fallback("2 voice files are missing, so the recording's own sound is used."))
        XCTAssertEqual(VoiceAvailability.decide(listed: 3, missing: 0, unreadable: 1),
                       .fallback("One voice file cannot be read, so the recording's own sound is used."))
        XCTAssertEqual(VoiceAvailability.decide(listed: 3, missing: 1, unreadable: 1),
                       .fallback("2 voice files are missing or cannot be read, so the recording's own sound is used."))
    }

    func testEveryFileGoneStillSaysSo() {
        // Spec: editor-voice-tracks R7.1
        XCTAssertEqual(VoiceAvailability.decide(listed: 2, missing: 2, unreadable: 0),
                       .fallback("2 voice files are missing, so the recording's own sound is used."))
    }

    func testTheSwitchIsOnlyEffectiveWhenUsable() {
        // Spec: editor-voice-tracks R7.1, R1.2
        XCTAssertTrue(VoiceAvailability.usable.isUsable)
        XCTAssertFalse(VoiceAvailability.fallback("x").isUsable)
        XCTAssertFalse(VoiceAvailability.none.isUsable)
    }

    // MARK: R1.4 waveform

    func testBucketsHoldTheLoudestSampleOfTheirShare() {
        // Spec: editor-voice-tracks R1.4
        var b = WaveformBuckets(totalFrames: 8, buckets: 4)
        b.add([0.1, -0.5, 0.2, 0.2, -0.9, 0, 0, 0.3])
        XCTAssertEqual(b.peaks, [0.5, 0.2, 0.9, 0.3])
    }

    func testBucketsAcrossBlocksMatchOneBlock() {
        // Spec: editor-voice-tracks R1.4
        let all: [Float] = (0..<1000).map { Float(sin(Double($0) / 7)) * 0.8 }
        var one = WaveformBuckets(totalFrames: 1000, buckets: 37)
        one.add(all)
        var many = WaveformBuckets(totalFrames: 1000, buckets: 37)
        var i = 0
        for size in [1, 99, 250, 400, 250] { many.add(Array(all[i..<i + size])); i += size }
        XCTAssertEqual(one.peaks, many.peaks)
    }

    func testBucketsIgnoreSamplesPastTheExpectedLength() {
        // Spec: editor-voice-tracks R1.4
        var b = WaveformBuckets(totalFrames: 4, buckets: 2)
        b.add([0.1, 0.1, 0.2, 0.2, 1, 1])
        XCTAssertEqual(b.peaks, [0.1, 0.2])
    }

    func testMoreBucketsThanFramesLeavesEmptyOnesAtZero() {
        // Spec: editor-voice-tracks R1.4
        var b = WaveformBuckets(totalFrames: 2, buckets: 4)
        b.add([0.5, 0.25])
        XCTAssertEqual(b.peaks.count, 4)
        XCTAssertEqual(b.peaks.max(), 0.5)
    }

    func testNormalisedWaveformScalesTheLoudestToOne() {
        // Spec: editor-voice-tracks R1.4
        XCTAssertEqual(WaveformBuckets.normalised([0.1, 0.4, 0.2]), [0.25, 1, 0.5])
        // A silent file stays flat.
        XCTAssertEqual(WaveformBuckets.normalised([0, 0.0004]), [0, 0])
    }
}
