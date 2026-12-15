import XCTest

/// Spec: docs/specs/display-changes.md (R1 to R4).
final class DisplayChangeRulesTests: XCTestCase {

    // Spec: display-changes R1
    func testLogLineSaysWhatWasPluggedOrPulled() {
        XCTAssertEqual(DisplayChange.logLine(removed: 1, added: 0, setChanged: true, now: "A"),
                       "Displays changed (1 unplugged). Now: A.")
        XCTAssertEqual(DisplayChange.logLine(removed: 0, added: 2, setChanged: true, now: "A, B"),
                       "Displays changed (2 connected). Now: A, B.")
        XCTAssertEqual(DisplayChange.logLine(removed: 1, added: 1, setChanged: true, now: "B"),
                       "Displays changed (1 unplugged, 1 connected). Now: B.")
    }
    // Spec: display-changes R1
    func testLogLineForTheSameDisplays() {
        XCTAssertEqual(DisplayChange.logLine(removed: 0, added: 0, setChanged: false, now: "A"),
                       "Display settings changed (resolution or arrangement). Now: A.")
    }

    private func follow(running: Bool = false, live: Bool = true, joined: Bool = true,
                        arranges: Bool = true, setChanged: Bool = true) -> DisplayChange.FollowUp {
        DisplayChange.followUp(isRunning: running, stageLive: live, joined: joined,
                               arranges: arranges, setChanged: setChanged)
    }

    // Spec: display-changes R2
    func testAChangeDuringAStartWaitsForTheStart() {
        XCTAssertEqual(follow(running: true, live: false), .deferToStart)
        XCTAssertEqual(follow(running: true), .deferToStart)
    }
    // Spec: display-changes R2
    func testNothingFollowsWithoutALiveJoinedArrangedSession() {
        XCTAssertEqual(follow(live: false), .nothing)
        XCTAssertEqual(follow(joined: false), .nothing)
        XCTAssertEqual(follow(arranges: false), .nothing)
    }
    // Spec: display-changes R2
    func testAPluggedOrPulledDisplayOnlyOpensWhatIsMissing() {
        XCTAssertEqual(follow(setChanged: true), .openMissing(.displaysConnectedOrDisconnected))
    }
    // Spec: display-changes R2
    func testNewSettingsOnTheSameDisplaysLeaveWindowsAlone() {
        XCTAssertEqual(follow(setChanged: false), .leaveWindows)
    }

    // Spec: display-changes R3
    func testAStartRetilesAfterwardsOnlyWhenItArrangesAndAChangeHappened() {
        XCTAssertTrue(DisplayChange.openMissingAfterStart(changedDuringStart: true, arranges: true))
        XCTAssertFalse(DisplayChange.openMissingAfterStart(changedDuringStart: false, arranges: true))
        XCTAssertFalse(DisplayChange.openMissingAfterStart(changedDuringStart: true, arranges: false))
    }

    // Spec: display-changes R4
    func testSnapBackReturnsTheLayoutsOwnStartingState() {
        XCTAssertTrue(DisplayChange.hiddenAfterRetile(userInitiated: true, layoutStartsHidden: true, hasPlacedSurface: true, wasHidden: false))
        XCTAssertFalse(DisplayChange.hiddenAfterRetile(userInitiated: true, layoutStartsHidden: false, hasPlacedSurface: false, wasHidden: true))
    }
    // Spec: display-changes R4
    func testADisplayChangeUnhidesWhenThePlacedMeetingIsGone() {
        XCTAssertFalse(DisplayChange.hiddenAfterRetile(userInitiated: false, layoutStartsHidden: true, hasPlacedSurface: false, wasHidden: true))
        XCTAssertTrue(DisplayChange.hiddenAfterRetile(userInitiated: false, layoutStartsHidden: false, hasPlacedSurface: true, wasHidden: true))
        XCTAssertFalse(DisplayChange.hiddenAfterRetile(userInitiated: false, layoutStartsHidden: true, hasPlacedSurface: true, wasHidden: false))
    }

    // MARK: R5. What a settled change sets going

    private let idle = DisplayChange.Moment(hasStage: false, sceneInUse: false, isRunning: false, stageLive: false,
                                            joined: false, arranges: false)
    /// A live, joined, arranged meeting (a take being recorded is the same moment: R5).
    private let live = DisplayChange.Moment(hasStage: true, sceneInUse: true, isRunning: false, stageLive: true,
                                            joined: true, arranges: true)
    private func reactions(_ moment: DisplayChange.Moment, removed: Int = 0, added: Int = 0, setChanged: Bool = true)
        -> [DisplayChange.Reaction] {
        DisplayChange.reactions(removed: removed, added: added, setChanged: setChanged, now: "A", moment: moment)
    }

    // Spec: display-changes R5
    func testIdleWithNoPreviewOnlyLogsRescuesAndRedrawsTheCard() {
        XCTAssertEqual(reactions(idle, removed: 1), [
            .log("Displays changed (1 unplugged). Now: A."), .scheduleRescue, .syncReadinessCard, .followUp(.nothing),
        ])
    }
    // Spec: display-changes R5
    func testIdleWithAPreviewStageTellsItButDoesNotRefreshItsCapture() {
        var preview = idle; preview.hasStage = true
        XCTAssertEqual(reactions(preview, added: 1), [
            .log("Displays changed (1 connected). Now: A."), .tellStage, .scheduleRescue, .syncReadinessCard,
            .followUp(.nothing),
        ])
    }
    // Spec: display-changes R5
    func testALiveSessionTellsTheStageRefreshesTheCaptureAndRetilesOnAPlug() {
        XCTAssertEqual(reactions(live, added: 1), [
            .log("Displays changed (1 connected). Now: A."), .tellStage, .refreshCapture, .scheduleRescue,
            .syncReadinessCard, .followUp(.openMissing(.displaysConnectedOrDisconnected)),
        ])
    }
    // Spec: display-changes R5
    func testALiveSessionLeavesWindowsAloneWhenTheDisplaysAreRearranged() {
        XCTAssertEqual(reactions(live, setChanged: false), [
            .log("Display settings changed (resolution or arrangement). Now: A."), .tellStage, .refreshCapture,
            .scheduleRescue, .syncReadinessCard, .followUp(.leaveWindows),
        ])
    }
    // Spec: display-changes R5
    func testAStartInFlightDefersTheRetileButStillLooksAfterThePictureAndTheCard() {
        var starting = live; starting.isRunning = true; starting.stageLive = false
        let list = reactions(starting, removed: 1)
        XCTAssertEqual(list.last, .followUp(.deferToStart))
        XCTAssertTrue(list.contains(.refreshCapture))
        XCTAssertTrue(list.contains(.scheduleRescue))
        XCTAssertTrue(list.contains(.syncReadinessCard))
    }
    // Spec: display-changes R5
    func testASessionThatArrangesNothingNeverRetiles() {
        var free = live; free.arranges = false
        XCTAssertEqual(reactions(free, removed: 1).last, .followUp(.nothing))
    }
    // Spec: display-changes R5
    func testTheLogAndTheStageAreAlwaysFirstAndTheFollowUpAlwaysLast() {
        for moment in [idle, live] {
            for setChanged in [true, false] {
                let list = reactions(moment, removed: setChanged ? 1 : 0, setChanged: setChanged)
                guard case .log = list.first else { return XCTFail("log first") }
                guard case .followUp = list.last else { return XCTFail("follow-up last") }
                XCTAssertEqual(list.filter { $0 == .scheduleRescue }.count, 1)
            }
        }
    }
}
