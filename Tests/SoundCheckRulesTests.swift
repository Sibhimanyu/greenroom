import XCTest

/// What the status says about the microphone, from the permission, what the recorder's mic is doing,
/// and whether sound actually arrives. Pure decisions only.
final class SoundCheckRulesTests: XCTestCase {
    private func verdict(_ permission: MicPermission = .authorized, _ state: MicState = .running(deviceName: "Mic"),
                         sinceSample: TimeInterval? = 0.1, quiet: TimeInterval? = 0,
                         wait: TimeInterval = SoundCheckRules.midTakeNoSamples) -> SoundVerdict {
        SoundCheckRules.verdict(SoundInput(permission: permission, micState: state, secondsWithoutSamples: sinceSample,
                                           secondsQuiet: quiet, noSamplesAfter: wait))
    }

    func testThresholdsAreTheAgreedOnes() {
        XCTAssertEqual(SoundCheckRules.preCheckWait, 1.5)
        XCTAssertEqual(SoundCheckRules.midTakeNoSamples, 3)
        XCTAssertEqual(SoundCheckRules.silenceAfter, 120)
        XCTAssertEqual(SoundCheckRules.silenceFloorDB, -70)
    }

    func testNeverAskedIsNotReady() {
        XCTAssertEqual(verdict(.notDetermined, .off, sinceSample: nil, quiet: nil), .notAskedYet)
        XCTAssertEqual(verdict(.notDetermined), .notAskedYet)
    }

    func testPermissionOff() {
        XCTAssertEqual(verdict(.denied, .off, sinceSample: nil, quiet: nil), .permissionOff)
        XCTAssertEqual(verdict(.restricted), .permissionOff)
    }

    func testAllowedButTheTapWasRefusedIsPermissionOff() {
        XCTAssertEqual(verdict(.authorized, .noPermission, sinceSample: nil, quiet: nil), .permissionOff)
    }

    func testNoDeviceAndFailed() {
        XCTAssertEqual(verdict(.authorized, .noDevice, sinceSample: nil, quiet: nil), .noDevice)
        XCTAssertEqual(verdict(.authorized, .failed(reason: "boom"), sinceSample: nil, quiet: nil), .failed("boom"))
    }

    func testOffAndAllowedIsReady() {
        XCTAssertEqual(verdict(.authorized, .off, sinceSample: nil, quiet: nil), .ready)
    }

    func testRunningNeedsSamplesFlowing() {
        XCTAssertEqual(verdict(sinceSample: 0.2), .ready)
        XCTAssertEqual(verdict(sinceSample: 2.9), .ready)
        XCTAssertEqual(verdict(sinceSample: 3), .notSendingSound)
        XCTAssertEqual(verdict(sinceSample: 40), .notSendingSound)
    }

    func testPreCheckUsesTheShorterWait() {
        XCTAssertEqual(verdict(sinceSample: 1.4, wait: SoundCheckRules.preCheckWait), .ready)
        XCTAssertEqual(verdict(sinceSample: 1.5, wait: SoundCheckRules.preCheckWait), .notSendingSound)
    }

    func testLongSilenceWithSamplesIsSilent() {
        XCTAssertEqual(verdict(sinceSample: 0.1, quiet: 119), .ready)
        XCTAssertEqual(verdict(sinceSample: 0.1, quiet: 120), .silent)
    }

    func testNoSamplesBeatsSilent() {
        XCTAssertEqual(verdict(sinceSample: 5, quiet: 500), .notSendingSound)
    }

    func testLevelRule() {
        XCTAssertTrue(SoundCheckRules.isLoud(dB: -40))
        XCTAssertTrue(SoundCheckRules.isLoud(dB: -69.9))
        XCTAssertFalse(SoundCheckRules.isLoud(dB: -70))
        XCTAssertFalse(SoundCheckRules.isLoud(dB: -.infinity))
        XCTAssertEqual(SoundCheckRules.decibels(peak: 1), 0, accuracy: 0.001)
        XCTAssertEqual(SoundCheckRules.decibels(peak: 0.1), -20, accuracy: 0.001)
        XCTAssertEqual(SoundCheckRules.decibels(peak: 0), -.infinity)
    }

    // MARK: Pill words

    func testPillWords() {
        XCTAssertNil(SoundCheckRules.pillProblem(.ready))
        XCTAssertNil(SoundCheckRules.pillProblem(.silent))
        XCTAssertEqual(SoundCheckRules.pillProblem(.notAskedYet), "Mic: not set up yet")
        XCTAssertEqual(SoundCheckRules.pillProblem(.permissionOff), "Mic: not allowed")
        XCTAssertEqual(SoundCheckRules.pillProblem(.noDevice), "Mic: not found")
        XCTAssertEqual(SoundCheckRules.pillProblem(.notSendingSound), "Mic: no sound")
        XCTAssertEqual(SoundCheckRules.pillProblem(.failed("x")), "Mic: won\u{2019}t start")
    }

    // MARK: Warning gate

    func testNoSoundWarnsAtOnce() {
        var gate = SoundWarningGate()
        XCTAssertEqual(gate.feed(.notSendingSound, now: 10, active: true), .show(.notSendingSound))
        XCTAssertEqual(gate.feed(.notSendingSound, now: 11, active: true), .none)
    }

    func testPermissionAndDeviceWarnAfterThreeSeconds() {
        for v in [SoundVerdict.permissionOff, .noDevice, .notAskedYet, .failed("x")] {
            var gate = SoundWarningGate()
            XCTAssertEqual(gate.feed(v, now: 10, active: true), .none)
            XCTAssertEqual(gate.feed(v, now: 12.9, active: true), .none)
            XCTAssertEqual(gate.feed(v, now: 13, active: true), .show(v))
        }
    }

    func testABlipDoesNotWarn() {
        var gate = SoundWarningGate()
        XCTAssertEqual(gate.feed(.noDevice, now: 10, active: true), .none)
        XCTAssertEqual(gate.feed(.ready, now: 11, active: true), .none)
        XCTAssertEqual(gate.feed(.noDevice, now: 12, active: true), .none)
        XCTAssertEqual(gate.feed(.noDevice, now: 14, active: true), .none)
        XCTAssertEqual(gate.feed(.noDevice, now: 15, active: true), .show(.noDevice))
    }

    func testClearsWhenSoundReturns() {
        var gate = SoundWarningGate()
        _ = gate.feed(.notSendingSound, now: 10, active: true)
        XCTAssertEqual(gate.feed(.ready, now: 20, active: true), .clear)
        XCTAssertEqual(gate.feed(.ready, now: 21, active: true), .none)
        XCTAssertEqual(gate.feed(.notSendingSound, now: 30, active: true), .show(.notSendingSound))
    }

    func testChangeOfProblemReplacesTheWarning() {
        var gate = SoundWarningGate()
        _ = gate.feed(.notSendingSound, now: 10, active: true)
        XCTAssertEqual(gate.feed(.noDevice, now: 11, active: true), .none)
        XCTAssertEqual(gate.feed(.noDevice, now: 14, active: true), .show(.noDevice))
    }

    func testSilentIsOneSoftWarningUntilSoundReturns() {
        var gate = SoundWarningGate()
        XCTAssertEqual(gate.feed(.silent, now: 10, active: true), .showSoft)
        XCTAssertEqual(gate.feed(.silent, now: 11, active: true), .none)
        XCTAssertEqual(gate.feed(.ready, now: 12, active: true), .none)
        XCTAssertEqual(gate.feed(.silent, now: 13, active: true), .showSoft)
    }

    func testInactiveClearsAndStaysQuiet() {
        var gate = SoundWarningGate()
        _ = gate.feed(.notSendingSound, now: 10, active: true)
        XCTAssertEqual(gate.feed(.notSendingSound, now: 11, active: false), .clear)
        XCTAssertEqual(gate.feed(.notSendingSound, now: 12, active: false), .none)
    }

    // MARK: End of take

    func testEndOfTakeSaysNoAudioTrack() {
        XCTAssertEqual(SoundCheckRules.endOfTakeNote(hadAudioTrack: false, micSentSound: false, gapSeconds: 0, takeSeconds: 60),
                       "This recording has no sound at all \u{2014} check your microphone.")
    }

    func testEndOfTakeSaysMicNeverRan() {
        XCTAssertEqual(SoundCheckRules.endOfTakeNote(hadAudioTrack: true, micSentSound: false, gapSeconds: 0, takeSeconds: 60),
                       "Your microphone never sent sound, so your voice is not in this recording.")
    }

    func testEndOfTakeSaysGaps() {
        XCTAssertEqual(SoundCheckRules.endOfTakeNote(hadAudioTrack: true, micSentSound: true, gapSeconds: 12.4, takeSeconds: 60),
                       "Your microphone dropped out for about 12 s, so that part has no sound from you.")
    }

    func testEndOfTakeSaysNothingWhenFineOrGapIsTiny() {
        XCTAssertNil(SoundCheckRules.endOfTakeNote(hadAudioTrack: true, micSentSound: true, gapSeconds: 0, takeSeconds: 60))
        XCTAssertNil(SoundCheckRules.endOfTakeNote(hadAudioTrack: true, micSentSound: true, gapSeconds: 1.5, takeSeconds: 60))
    }

    // MARK: Review fixes

    func testReopeningMicGivesNoVerdictAndKeepsTheLastOne() {
        let reopening = SoundInput(permission: .authorized, micState: .running(deviceName: "Mic"),
                                   secondsWithoutSamples: nil, secondsQuiet: nil)
        XCTAssertEqual(SoundCheckRules.heldVerdict(previous: .ready, input: reopening), .ready)
        XCTAssertEqual(SoundCheckRules.heldVerdict(previous: .notSendingSound, input: reopening), .notSendingSound)
        let flowing = SoundInput(permission: .authorized, micState: .running(deviceName: "Mic"),
                                 secondsWithoutSamples: 5, secondsQuiet: 5)
        XCTAssertEqual(SoundCheckRules.heldVerdict(previous: .ready, input: flowing), .notSendingSound)
        let off = SoundInput(permission: .authorized, micState: .off, secondsWithoutSamples: nil, secondsQuiet: nil)
        XCTAssertEqual(SoundCheckRules.heldVerdict(previous: .notSendingSound, input: off), .ready)
    }

    func testWarningsOnlyWhenTheRecorderNeedsTheMic() {
        func active(take: Bool = false, live: Bool = false, secs: TimeInterval = 10, needs: Bool, shown: Bool = false) -> Bool {
            SoundCheckRules.warningActive(takeRunning: take, meetingLive: live, secondsLive: secs, recorderNeedsMic: needs, promptShown: shown)
        }
        XCTAssertTrue(active(take: true, needs: true))
        XCTAssertTrue(active(live: true, needs: true))
        XCTAssertFalse(active(live: true, needs: false), "live meeting, nothing recording: no toast")
        XCTAssertFalse(active(live: true, secs: 1, needs: true), "inside the grace")
        XCTAssertFalse(active(take: true, needs: true, shown: true), "the pre-check already told them")
        XCTAssertFalse(active(needs: true))
    }

    func testPreCheckSteps() {
        func step(got: Bool = false, _ v: SoundVerdict = .ready, _ s: MicState = .off, _ t: TimeInterval = 0) -> PreCheckStep {
            SoundCheckRules.preCheckStep(gotSamples: got, verdict: v, micState: s, sinceProbe: t)
        }
        XCTAssertEqual(step(got: true), .pass)
        XCTAssertEqual(step(), .waiting)
        // A problem only counts once the microphone has answered (state moved off "off").
        XCTAssertEqual(step(.permissionOff, .off, 1), .waiting)
        XCTAssertEqual(step(.noDevice, .noDevice, 1), .problem(.noDevice))
        XCTAssertEqual(step(.notSendingSound, .running(deviceName: "Mic"), 2), .problem(.notSendingSound))
        XCTAssertEqual(step(.ready, .running(deviceName: "Mic"), 1), .waiting)
        XCTAssertEqual(step(.ready, .off, SoundCheckRules.preCheckWait + 2.6), .timedOut)
    }

    func testAPromptNobodyAnswersCancelsTheStart() {
        XCTAssertEqual(SoundCheckRules.answerWhenUnattended, .cancel)
        XCTAssertEqual(SoundCheckRules.promptTimeout, 600)
    }

    func testRecordPromptMemoryResetsWhenTheStartFails() {
        var m = PreCheckPromptState()
        XCTAssertFalse(m.silencing)
        m.recordAnywayChosen()
        XCTAssertTrue(m.silencing)
        m.flowAbandoned()   // beginTake threw
        XCTAssertFalse(m.silencing)
        m.recordAnywayChosen()
        m.flowBegan()       // the next start
        XCTAssertFalse(m.silencing)
        m.recordAnywayChosen()
        m.liveEnded()
        XCTAssertFalse(m.silencing)
    }

    func testGapsCountFromTheFirstSample() {
        XCTAssertNil(SoundCheckRules.gapSeconds(lastSample: nil, now: 100))
        XCTAssertEqual(SoundCheckRules.gapSeconds(lastSample: 98, now: 100), 2)
        XCTAssertNil(SoundCheckRules.gapSeconds(lastSample: 99.5, now: 100))
    }
}
