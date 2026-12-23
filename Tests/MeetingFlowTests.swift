import XCTest

/// The window <-> Bar flow (studio-recording R76; meeting-surface R15 to R21). It carries over, case for case,
/// what `MeetingCollapse` and the coordinator's `move` / `giveRoomToNeighbourIfPlaced` /
/// `meetingWindowClosedByUser` decided before, then pins the decisions that lived only in the coordinator:
/// the person-vs-code guard, the neighbour's room and the speaker tile.
final class MeetingFlowTests: XCTestCase {
    private typealias M = MeetingSurface
    private typealias F = MeetingSurface.Facts

    /// A live meeting with the window up, a Bar installed, nothing placed.
    private func facts(morph: CGFloat? = nil, open: Bool = true, live: Bool = true, reopenWindow: Bool = true,
                       hidden: Bool = false, bar: Bool = true, placedFull: Bool = false, slot: Bool = false,
                       arranged: Bool = false, nothing: Bool = false, inMeeting: Bool = true,
                       placesMeeting: Bool = false, views: Bool = false) -> F {
        F(morphHeading: morph, windowOpen: open, live: live, reopenIsWindow: reopenWindow, windowHidden: hidden,
          barInstalled: bar, placedFull: placedFull, meetingIsSlot: slot, arranged: arranged, sharesNothing: nothing,
          inMeeting: inMeeting, placesMeeting: placesMeeting, viewWindowsOpen: views)
    }

    // MARK: Sizes (R15)

    // Spec: meeting-surface R15
    func testAMorphHeadingSomewhereDecidesTheSize() {
        XCTAssertEqual(facts(morph: 1, open: false, reopenWindow: false).size, .window)
        XCTAssertEqual(facts(morph: 0, open: true, reopenWindow: true).size, .bar)
    }
    // Spec: meeting-surface R15
    func testNoOpenWindowIsTheBar() {
        XCTAssertEqual(facts(open: false, live: false).size, .bar)
        XCTAssertEqual(facts(open: false, live: true, reopenWindow: true).size, .bar)
    }
    // Spec: meeting-surface R15
    func testLiveFollowsTheModelsReopenTarget() {
        XCTAssertEqual(facts(live: true, reopenWindow: true, hidden: true).size, .window)
        XCTAssertEqual(facts(live: true, reopenWindow: false, hidden: false).size, .bar)
    }
    // Spec: meeting-surface R15
    func testNotLiveFollowsWhetherTheWindowIsHidden() {
        XCTAssertEqual(facts(live: false, hidden: true).size, .bar)
        XCTAssertEqual(facts(live: false, hidden: false).size, .window)
    }
    func testThereAreTwoSizes() {
        XCTAssertNil(MeetingSize(rawValue: "mini"))
        XCTAssertEqual(MeetingSize(rawValue: "bar"), .bar)
        XCTAssertEqual(MeetingSize(rawValue: "window"), .window)
    }

    // MARK: Moves (R16, R17, R11.2)

    // Spec: meeting-surface R16
    func testAMoveToTheBarNeedsABar() {
        XCTAssertEqual(M.movePlan(to: .bar, facts: facts(bar: true)).move, .collapse)
        XCTAssertEqual(M.movePlan(to: .bar, facts: facts(bar: false)), .stay)
    }
    // Spec: meeting-surface R16
    func testTheWindowComesBackWithOrWithoutABar() {
        for bar in [true, false] {
            let plan = M.movePlan(to: .window, facts: facts(open: false, bar: bar))
            XCTAssertEqual(plan, MeetingSurface.MovePlan(move: .expand, event: .expand))
        }
    }
    // Spec: meeting-surface R16
    func testTheSameSizeStays() {
        XCTAssertEqual(M.movePlan(to: .bar, facts: facts(open: false)), .stay)
        XCTAssertEqual(M.movePlan(to: .window, facts: facts()), .stay)
    }
    // Spec: studio-recording R76
    func testTheEventIsTheCodesOrThePersons() {
        XCTAssertEqual(M.movePlan(to: .bar, facts: facts()).event, .collapse)
        XCTAssertEqual(M.movePlan(to: .bar, byPerson: true, facts: facts()).event, .collapseByPerson)
    }
    // Spec: studio-recording R76 (R11.2, R18.9, R30.2)
    func testSharingNothingRefusesACodeCollapseButTakesThePersons() {
        XCTAssertEqual(M.movePlan(to: .bar, byPerson: false, facts: facts(nothing: true)), .stay)
        XCTAssertEqual(M.movePlan(to: .bar, byPerson: true, facts: facts(nothing: true)).move, .collapse)
        // Coming up is never refused.
        XCTAssertEqual(M.movePlan(to: .window, facts: facts(open: false, nothing: true)).move, .expand)
    }
    // Spec: studio-recording R76
    func testAPersonsCollapseWithNoBarStaysAndSaysNothing() {
        XCTAssertEqual(M.movePlan(to: .bar, byPerson: true, facts: facts(bar: false)), .stay)
    }

    // MARK: The neighbour's room (R20)

    // Spec: meeting-surface R20
    func testAFullSizePlacedMeetingHandsItsRoomToTheNeighbourWhenTheSessionArranges() {
        let full = facts(placedFull: true, arranged: true)
        XCTAssertTrue(M.movePlan(to: .bar, facts: full).neighbourTakesRoom)
        XCTAssertFalse(M.movePlan(to: .bar, facts: facts(placedFull: true, arranged: false)).neighbourTakesRoom)
        XCTAssertFalse(M.movePlan(to: .bar, facts: facts(placedFull: false, arranged: true)).neighbourTakesRoom)
        XCTAssertFalse(M.movePlan(to: .bar, facts: facts(placedFull: true, slot: true, arranged: true)).neighbourTakesRoom)
    }
    // Spec: studio-recording R76
    func testComingBackToTheWindowNeverTakesTheNeighboursRoom() {
        let plan = M.movePlan(to: .window, facts: facts(open: false, placedFull: true, arranged: true))
        XCTAssertFalse(plan.neighbourTakesRoom)
    }
    // Spec: studio-recording R76
    func testARefusedCollapseTakesNoRoom() {
        let refused = M.movePlan(to: .bar, facts: facts(placedFull: true, arranged: true, nothing: true))
        XCTAssertEqual(refused, .stay)
    }

    // MARK: Expand and toggle (R18, R19)

    // Spec: meeting-surface R18
    func testExpandDuringAMorphTurnsItRound() {
        XCTAssertEqual(M.expandPlan(facts: facts(morph: 0.5)), .turnRound)
        XCTAssertEqual(M.expandPlan(facts: facts(morph: 1, open: false)), .turnRound)
    }
    // Spec: meeting-surface R18
    func testExpandFromACoveredBarOpensTheWindow() {
        XCTAssertEqual(M.expandPlan(facts: facts()), .openWindow)
        XCTAssertEqual(M.expandPlan(facts: facts(open: false)), .step)
    }
    // Spec: meeting-surface R19
    func testToggleDuringAMorphGoesTheOtherWay() {
        XCTAssertEqual(M.togglePlan(facts: facts(morph: 0)), .expandFromBar)
        XCTAssertEqual(M.togglePlan(facts: facts(morph: 1)), .shrinkToBar)
        // Quirk kept: anything but 0 shrinks.
        XCTAssertEqual(M.togglePlan(facts: facts(morph: 0.5)), .shrinkToBar)
    }
    // Spec: meeting-surface R19
    func testToggleWithoutAMorphFollowsTheSize() {
        XCTAssertEqual(M.togglePlan(facts: facts()), .collapse)
        var covered = facts(); covered.windowInSight = false
        XCTAssertEqual(M.togglePlan(facts: covered), .expandFromBar, "the Bar is what shows: one click brings the window up")
        XCTAssertEqual(M.togglePlan(facts: facts(open: false)), .expandFromBar)
    }

    // MARK: Closing (R18.9, R20)

    // Spec: studio-recording R76
    func testTheCloseEventIsThePersonsOrTheCodes() {
        XCTAssertEqual(M.closePlan(byPerson: true, facts: F()).event, .windowClosedByPerson)
        XCTAssertEqual(M.closePlan(byPerson: false, facts: F()).event, .windowClosedByCode)
    }
    // Spec: meeting-surface R20
    func testClosingByHandHandsTheRoomOnlyWhenNothingElseShowsTheMeeting() {
        func room(arranged: Bool = true, inMeeting: Bool = true, places: Bool = true, views: Bool = false) -> Bool {
            M.closePlan(byPerson: true, facts: facts(arranged: arranged, inMeeting: inMeeting,
                                                     placesMeeting: places, views: views)).neighbourTakesRoom
        }
        XCTAssertTrue(room())
        XCTAssertFalse(room(arranged: false))
        XCTAssertFalse(room(inMeeting: false))
        XCTAssertFalse(room(places: false))
        XCTAssertFalse(room(views: true))
    }
    // Spec: studio-recording R76
    func testACodeCloseNeverHandsOverTheRoom() {
        let f = facts(arranged: true, placesMeeting: true)
        XCTAssertFalse(M.closePlan(byPerson: false, facts: f).neighbourTakesRoom)
    }

    // MARK: Reopen (R21)

    // Spec: meeting-surface R21
    func testReopenShrunkIgnoresMorphsAndOpenWindows() {
        XCTAssertTrue(facts(live: true, reopenWindow: false, hidden: false).shrunkForReopen)
        XCTAssertFalse(facts(live: true, reopenWindow: true, hidden: true).shrunkForReopen)
        XCTAssertTrue(facts(live: false, reopenWindow: false, hidden: true).shrunkForReopen)
        XCTAssertFalse(facts(live: false, reopenWindow: true, hidden: false).shrunkForReopen)
    }
}
