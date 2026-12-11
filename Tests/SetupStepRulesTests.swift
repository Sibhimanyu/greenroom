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

    func testHomeGapsListRequiredStepsNotYesOrProvenBroken() {
        let allYes: [SetupPermission: PermissionFlag] = [.microphone: .allowed, .camera: .allowed,
                                                         .screenRecording: .allowed, .accessibility: .allowed]
        XCTAssertEqual(SetupStepRules.homeGaps(flags: allYes, failedProof: []), [])
        var flags = allYes
        flags[.camera] = .denied
        flags[.accessibility] = .notAsked
        XCTAssertEqual(SetupStepRules.homeGaps(flags: flags, failedProof: []), [.camera, .accessibility])
        XCTAssertEqual(SetupStepRules.homeGaps(flags: allYes, failedProof: [.screenRecording]), [.screenRecording])
        XCTAssertEqual(SetupStepRules.homeGaps(flags: [:], failedProof: []).count, 4)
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
}
