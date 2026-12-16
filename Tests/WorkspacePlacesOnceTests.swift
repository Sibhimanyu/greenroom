import XCTest
import CoreGraphics

/// Rule 1 of the owner's 2026-12-15 workspace rules: a workspace places windows once. Start, choosing a workspace
/// and Snap Back place; in between nothing tugs. A display change opens only what is missing.
final class WorkspacePlacesOnceTests: XCTestCase {

    private typealias Rules = LayoutPlacementRules
    private let all = PlacementTrigger.allCases
    private let explicit: Set<PlacementTrigger> = [.start, .switchedLayout, .snapBack]

    // MARK: Trigger x window state

    /// The whole table: what each trigger does to a window in each state (the owner has not closed it).
    func testTheTriggerByWindowStateTable() {
        for trigger in all {
            for state in PlacedWindowState.allCases {
                let expected: Bool
                if explicit.contains(trigger) {
                    expected = true
                } else if [.windowAppeared, .meetingShown, .displaysConnectedOrDisconnected].contains(trigger) {
                    expected = state == .neverPlaced
                } else {
                    expected = false
                }
                XCTAssertEqual(Rules.shouldPlace(trigger, state), expected, "\(trigger) \(state)")
            }
        }
    }

    func testOnlyStartASwitchAndSnapBackAreExplicit() {
        for trigger in all { XCTAssertEqual(Rules.isExplicit(trigger), explicit.contains(trigger), "\(trigger)") }
    }

    // MARK: A window the owner closed

    func testAWindowTheOwnerClosedIsNotReopenedByAnyPassButAnExplicitOne() {
        for trigger in all {
            XCTAssertEqual(Rules.shouldPlace(trigger, .neverPlaced, ownerClosed: true), explicit.contains(trigger), "\(trigger)")
        }
    }

    func testTheLedgerKeepsClosedWindowsClosedUntilAnExplicitPass() {
        var ledger = ClosedByOwner()
        ledger.ownerClosed(.projector)
        ledger.ownerClosed(.view(.selfView))
        XCTAssertTrue(ledger.contains(.projector))
        XCTAssertTrue(ledger.contains(.view(.selfView)))
        XCTAssertFalse(ledger.contains(.recordingPanel))
        ledger.opened(.projector)
        XCTAssertFalse(ledger.contains(.projector))
        ledger.explicitPass()
        XCTAssertFalse(ledger.contains(.view(.selfView)))
    }

    // MARK: A display change opens only the missing pieces

    func testADisplayChangeOpensAMissingPieceOnlyIfTheOwnerDidNotCloseIt() {
        XCTAssertTrue(Rules.shouldPlace(.displaysConnectedOrDisconnected, .neverPlaced, ownerClosed: false))
        XCTAssertFalse(Rules.shouldPlace(.displaysConnectedOrDisconnected, .neverPlaced, ownerClosed: true))
    }

    func testADisplayChangeLeavesEveryOpenWindowAlone() {
        for state in [PlacedWindowState.placed, .movedByHand] {
            XCTAssertFalse(Rules.shouldPlace(.displaysConnectedOrDisconnected, state), "\(state)")
        }
    }

    // MARK: A hand-moved Projector

    func testExplicitPassesOverrideAProjectorTheOwnerMoved() {
        for trigger in all {
            XCTAssertEqual(Rules.ownerMoveHolds(trigger, ownerTookOver: true), !explicit.contains(trigger), "\(trigger)")
            XCTAssertFalse(Rules.ownerMoveHolds(trigger, ownerTookOver: false), "\(trigger)")
        }
    }

    // MARK: Stale runs

    func testAStaleRunNeverMovesAnything() {
        var runs = PlacementRun()
        let first = runs.begin()
        XCTAssertTrue(runs.isCurrent(first))
        let second = runs.begin()
        XCTAssertFalse(runs.isCurrent(first), "a late window of the first run must not move")
        XCTAssertTrue(runs.isCurrent(second))
    }

    // Review: Snap Back during a start carries the unfinished opens over; choosing a workspace still cancels them.
    func testSnapBackCarriesTheRunningOpensOverAndAWorkspaceCancelsThem() {
        var runs = PlacementRun()
        let start = runs.begin()
        let snap = runs.beginCarryingOver()
        XCTAssertTrue(runs.isCurrent(snap))
        XCTAssertTrue(runs.isCurrent(start), "the start's unfinished open still counts")
        let again = runs.beginCarryingOver()
        XCTAssertTrue(runs.isCurrent(start)); XCTAssertTrue(runs.isCurrent(snap)); XCTAssertTrue(runs.isCurrent(again))
        let other = runs.begin()
        XCTAssertFalse(runs.isCurrent(start)); XCTAssertFalse(runs.isCurrent(snap)); XCTAssertFalse(runs.isCurrent(again))
        XCTAssertTrue(runs.isCurrent(other))
        runs.cancelAll()
        XCTAssertFalse(runs.isCurrent(other))
    }

    func testEndingTheSessionStalesEveryRun() {
        var runs = PlacementRun()
        let run = runs.begin()
        runs.cancelAll()
        XCTAssertFalse(runs.isCurrent(run))
    }

    // MARK: An unreadable frame after a placement

    func testAWindowWeCannotReadIsPlacedOnceWePlacedIt() {
        XCTAssertEqual(Rules.state(reading: .unreadable, placed: nil, wasPlaced: true), .placed)
        XCTAssertEqual(Rules.state(reading: .unreadable, placed: nil, wasPlaced: false), .neverPlaced)
    }

    func testNoWindowIsNeverPlacedWhateverWePlacedBefore() {
        XCTAssertEqual(Rules.state(reading: .noWindow, placed: nil, wasPlaced: true), .neverPlaced)
    }

    func testAReadableFrameIsComparedWithTheOneWePlaced() {
        let placed = CGRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertEqual(Rules.state(reading: .frame(placed), placed: placed, wasPlaced: true), .placed)
        XCTAssertEqual(Rules.state(reading: .frame(placed.offsetBy(dx: 80, dy: 0)), placed: placed, wasPlaced: true), .movedByHand)
    }

    // MARK: Display changes follow up by opening what is missing

    func testAPluggedDisplayFollowsUpByOpeningWhatIsMissing() {
        let up = DisplayChange.followUp(isRunning: false, stageLive: true, joined: true, arranges: true, setChanged: true)
        XCTAssertEqual(up, .openMissing(.displaysConnectedOrDisconnected))
        XCTAssertFalse(Rules.isExplicit(.displaysConnectedOrDisconnected))
    }
}
