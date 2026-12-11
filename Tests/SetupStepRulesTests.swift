import XCTest

/// The setup guide's permission steps: order, what is required, and the four honest states.
final class SetupStepRulesTests: XCTestCase {
    func testOrderIsFixed() {
        XCTAssertEqual(SetupStepRules.steps(browserInUse: true),
                       [.microphone, .camera, .screenRecording, .accessibility, .notifications, .browser])
    }

    func testBrowserStepOnlyWhenABrowserIsInUse() {
        XCTAssertFalse(SetupStepRules.steps(browserInUse: false).contains(.browser))
        XCTAssertEqual(SetupStepRules.steps(browserInUse: false).count, 5)
    }

    func testRequiredAreTheFourThatBreakTheMeeting() {
        XCTAssertEqual(SetupPermission.allCases.filter(SetupStepRules.isRequired),
                       [.microphone, .camera, .screenRecording, .accessibility])
    }

    func testFlagAloneNeverReadsAllowed() {
        XCTAssertEqual(SetupStepRules.state(flag: .allowed, proof: .waiting(seconds: 0)), .checking)
        XCTAssertEqual(SetupStepRules.state(flag: .allowed, proof: .waiting(seconds: 3.9)), .checking)
    }

    func testNoProofAfterAFewSecondsIsNotWorking() {
        XCTAssertEqual(SetupStepRules.state(flag: .allowed, proof: .waiting(seconds: SetupStepRules.proofTimeout)), .allowedNotWorking)
        XCTAssertEqual(SetupStepRules.state(flag: .allowed, proof: .failed), .allowedNotWorking)
    }

    func testProvenIsAllowed() {
        XCTAssertEqual(SetupStepRules.state(flag: .allowed, proof: .proven), .allowed)
    }

    func testNotAskedAndOffIgnoreProof() {
        XCTAssertEqual(SetupStepRules.state(flag: .notAsked, proof: .proven), .notAsked)
        XCTAssertEqual(SetupStepRules.state(flag: .denied, proof: .proven), .off)
    }

    func testChipWordsAreTheFourStates() {
        XCTAssertEqual(SetupStepRules.chipWords(.notAsked), "Not asked")
        XCTAssertEqual(SetupStepRules.chipWords(.allowed), "Allowed")
        XCTAssertEqual(SetupStepRules.chipWords(.off), "Off")
        XCTAssertEqual(SetupStepRules.chipWords(.allowedNotWorking), "Allowed but not working")
    }

    func testButtonPerState() {
        XCTAssertEqual(SetupStepRules.primaryAction(.notAsked), .ask)
        XCTAssertEqual(SetupStepRules.primaryAction(.off), .openSettings)
        XCTAssertEqual(SetupStepRules.primaryAction(.allowedNotWorking), .openSettingsAndFinder)
        XCTAssertEqual(SetupStepRules.primaryAction(.allowed), .none)
    }

    func testAttentionOnlyForRequiredStepsThatAreNotAllowed() {
        XCTAssertTrue(SetupStepRules.needsAttention(.microphone, .notAsked))
        XCTAssertTrue(SetupStepRules.needsAttention(.camera, .allowedNotWorking))
        XCTAssertFalse(SetupStepRules.needsAttention(.camera, .allowed))
        XCTAssertFalse(SetupStepRules.needsAttention(.camera, .checking))
        XCTAssertFalse(SetupStepRules.needsAttention(.notifications, .off))
        XCTAssertFalse(SetupStepRules.needsAttention(.browser, .notAsked))
    }

    func testFirstFailingFollowsTheOrder() {
        let states: [SetupPermission: SetupStepState] = [.microphone: .allowed, .camera: .allowed,
                                                         .screenRecording: .off, .accessibility: .notAsked]
        XCTAssertEqual(SetupStepRules.firstFailing(states, browserInUse: false), .screenRecording)
        XCTAssertNil(SetupStepRules.firstFailing(
            [.microphone: .allowed, .camera: .allowed, .screenRecording: .allowed, .accessibility: .allowed, .notifications: .off],
            browserInUse: true))
    }

    private let all4: Set<SetupPermission> = [.microphone, .camera, .screenRecording, .accessibility]

    func testHomeGapsListRequiredStepsNotYesOrProvenBroken() {
        let allYes: [SetupPermission: PermissionFlag] = [.microphone: .allowed, .camera: .allowed,
                                                         .screenRecording: .allowed, .accessibility: .allowed]
        XCTAssertEqual(SetupStepRules.homeGaps(flags: allYes, failedProof: [], used: all4), [])
        var flags = allYes
        flags[.camera] = .denied
        flags[.accessibility] = .notAsked
        XCTAssertEqual(SetupStepRules.homeGaps(flags: flags, failedProof: [], used: all4), [.camera, .accessibility])
        XCTAssertEqual(SetupStepRules.homeGaps(flags: allYes, failedProof: [.screenRecording], used: all4), [.screenRecording])
        XCTAssertEqual(SetupStepRules.homeGaps(flags: [:], failedProof: [], used: all4).count, 4)
    }

    func testResumeReadsOnlyKnownSteps() {
        XCTAssertEqual(SetupStepRules.resume("screenRecording"), .screenRecording)
        XCTAssertNil(SetupStepRules.resume("nope"))
        XCTAssertNil(SetupStepRules.resume(nil))
    }

    func testEveryStepHasWordsAndAnExactPane() {
        for step in SetupPermission.allCases {
            XCTAssertFalse(SetupStepRules.why(step).isEmpty)
            XCTAssertTrue(SetupStepRules.settingsAddress(step).hasPrefix("x-apple.systempreferences:"))
        }
        XCTAssertTrue(SetupStepRules.settingsAddress(.screenRecording).hasSuffix("Privacy_ScreenCapture"))
    }

    func testStaleCopyWordsAreThePlainOnes() {
        XCTAssertEqual(SetupStepRules.stateNote(.microphone, .allowedNotWorking),
                       "macOS is remembering an older copy of Greenroom. In System Settings, remove Greenroom with \u{2212}, add it back, then reopen.")
    }

    func testOnlyScreenRecordingAsksForARelaunch() {
        XCTAssertTrue(SetupStepRules.needsRelaunch(.screenRecording, .allowedNotWorking))
        XCTAssertFalse(SetupStepRules.needsRelaunch(.microphone, .allowedNotWorking))
    }

    func testNoClassWordInTheCopy() {
        for step in SetupPermission.allCases {
            XCTAssertFalse(SetupStepRules.why(step).lowercased().contains("class"))
        }
    }

    // MARK: Review fixes

    func testProofTimeoutIsTenSeconds() {
        XCTAssertEqual(SetupStepRules.proofTimeout, 10)
        XCTAssertEqual(SetupStepRules.state(flag: .allowed, proof: .waiting(seconds: 9.9)), .checking)
    }

    // Which steps Home counts: only what is used.
    func testHomeCountsOnlyWhatIsUsed() {
        let used = SetupStepRules.usedSteps(cameraOff: true, capturesScreen: false, layoutMovesWindows: false)
        XCTAssertEqual(used, [.microphone])
        XCTAssertEqual(SetupStepRules.usedSteps(cameraOff: false, capturesScreen: true, layoutMovesWindows: true), all4)
        XCTAssertEqual(SetupStepRules.usedSteps(cameraOff: false, capturesScreen: false, layoutMovesWindows: true),
                       [.microphone, .camera, .accessibility])
        // Nothing is granted: only the used ones are gaps.
        XCTAssertEqual(SetupStepRules.homeGaps(flags: [:], failedProof: [.screenRecording], used: used), [.microphone])
        XCTAssertEqual(SetupStepRules.homeGaps(flags: [:], failedProof: [], used: all4).count, 4)
    }

    // What gets persisted as a failure.
    func testOnlyTheStepOnScreenCanRecordATimeout() {
        XCTAssertEqual(SetupStepRules.failureChange(isCurrent: true, flag: .allowed, state: .allowedNotWorking), .record)
        XCTAssertEqual(SetupStepRules.failureChange(isCurrent: false, flag: .allowed, state: .allowedNotWorking), .keep)
        XCTAssertEqual(SetupStepRules.failureChange(isCurrent: false, flag: .allowed, state: .checking), .keep)
        XCTAssertEqual(SetupStepRules.failureChange(isCurrent: true, flag: .allowed, state: .allowedNotChecked), .keep)
        XCTAssertEqual(SetupStepRules.failureChange(isCurrent: false, flag: .allowed, state: .allowed), .clear)
        XCTAssertEqual(SetupStepRules.failureChange(isCurrent: false, flag: .denied, state: .off), .clear)
    }

    // Leaving a step mid-check.
    func testLeavingAStepMidCheckForgetsThePendingTimeout() {
        XCTAssertEqual(SetupStepRules.afterLeaving(proven: false, failed: false), .resetToFlag)
        XCTAssertEqual(SetupStepRules.afterLeaving(proven: true, failed: false), .keep)
        XCTAssertEqual(SetupStepRules.afterLeaving(proven: false, failed: true), .keep)
        // And a reset step reads "checking" again, never "not working".
        XCTAssertEqual(SetupStepRules.state(flag: .allowed, proof: .waiting(seconds: 0)), .checking)
    }

    // The in-meeting proof source.
    func testNoProbesDuringAMeeting() {
        for step in [SetupPermission.microphone, .camera, .screenRecording] {
            XCTAssertEqual(SetupStepRules.proofPlan(step, busy: false, runningProof: false), .runProbe)
            XCTAssertEqual(SetupStepRules.proofPlan(step, busy: true, runningProof: false), .checkAfterMeeting)
            XCTAssertEqual(SetupStepRules.proofPlan(step, busy: true, runningProof: true), .useRunningSession)
        }
        XCTAssertEqual(SetupStepRules.proofPlan(.accessibility, busy: true, runningProof: false), .runProbe)
        XCTAssertEqual(SetupStepRules.state(flag: .allowed, proof: .notChecked), .allowedNotChecked)
        XCTAssertEqual(SetupStepRules.stateNote(.camera, .allowedNotChecked), "Check after the meeting.")
        XCTAssertFalse(SetupStepRules.needsAttention(.camera, .allowedNotChecked))
        XCTAssertEqual(SetupStepRules.primaryAction(.allowedNotChecked), .none)
    }

    // Saved failures never go stale.
    func testStaleFailuresAreDropped() {
        let flags: [SetupPermission: PermissionFlag] = [.microphone: .allowed, .camera: .allowed,
                                                        .screenRecording: .allowed, .accessibility: .denied]
        XCTAssertEqual(SetupStepRules.standingFailures([.microphone, .camera, .accessibility], flags: flags, working: [.camera]),
                       [.microphone])
        XCTAssertEqual(SetupStepRules.failuresAtLaunch([.microphone, .screenRecording, .accessibility], flags: flags), [.microphone])
    }

    func testBrowserPollIsOnlyOnItsStepAndNotFasterThanTwoSeconds() {
        XCTAssertFalse(SetupStepRules.browserPollDue(current: .microphone, secondsSinceLast: nil))
        XCTAssertTrue(SetupStepRules.browserPollDue(current: .browser, secondsSinceLast: nil))
        XCTAssertFalse(SetupStepRules.browserPollDue(current: .browser, secondsSinceLast: 1))
        XCTAssertTrue(SetupStepRules.browserPollDue(current: .browser, secondsSinceLast: 2))
    }

    func testReopenWaitsForQuitAndOpensOneCopy() {
        let args = SetupStepRules.reopenArguments(pid: 123, bundlePath: "/A b/Greenroom.app")
        XCTAssertEqual(args[0], "-c")
        XCTAssertTrue(args[1].contains("kill -0"))
        XCTAssertFalse(args[1].contains(" -n"))
        XCTAssertFalse(args[1].contains("/A b"))   // the path is an argument, never spliced into the script
        XCTAssertEqual(Array(args.suffix(2)), ["/A b/Greenroom.app", "123"])
    }

    // MARK: Nothing waits forever

    func testNotificationsAllowedFlagIsEnoughToBeAllowed() {
        for proof in [SetupProof.waiting(seconds: 0), .waiting(seconds: 99), .notChecked, .proven] {
            XCTAssertEqual(SetupStepRules.state(.notifications, flag: .allowed, proof: proof), .allowed)
        }
        XCTAssertEqual(SetupStepRules.state(.notifications, flag: .denied, proof: .proven), .off)
        XCTAssertEqual(SetupStepRules.state(.notifications, flag: .notAsked, proof: .proven), .notAsked)
    }

    func testStepStateForOtherStepsStillNeedsProof() {
        for step in SetupPermission.allCases where step != .notifications {
            XCTAssertEqual(SetupStepRules.state(step, flag: .allowed, proof: .waiting(seconds: 0)), .checking)
        }
    }

    func testAlreadyAllowedStepStartsItsProbeOrResolvesOnEntry() {
        for step in SetupPermission.allCases {
            let state = SetupStepRules.state(step, flag: .allowed, proof: .waiting(seconds: 0))
            if state == .checking {
                XCTAssertEqual(SetupStepRules.proofPlan(step, busy: false, runningProof: false), .runProbe, "\(step)")
            } else {
                XCTAssertEqual(state, .allowed, "\(step)")
            }
        }
    }

    func testEveryWaitingStepTimesOut() {
        for step in SetupPermission.allCases where step != .notifications {
            XCTAssertEqual(SetupStepRules.state(step, flag: .allowed, proof: .waiting(seconds: SetupStepRules.proofTimeout)),
                           .allowedNotWorking, "\(step)")
        }
    }
}
