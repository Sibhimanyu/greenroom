import XCTest

// Spec: docs/specs/stage-mode.md S9.15 (fresh codes every session): made on first need, kept from Home into the session,
// dropped at the end, fresh the next time.
final class SessionCodeLedgerTests: XCTestCase {
    func testMadeOnFirstNeedThenKept() {
        var l = SessionCodeLedger()
        XCTAssertTrue(l.need(), "nothing yet: make a pair")
        l.made()
        XCTAssertFalse(l.need(), "Home asked first; pressing Start reuses the same pair")
        XCTAssertFalse(l.need())
        XCTAssertEqual(l.serial, 1)
    }

    func testDroppedAtTheEndAndFreshNextTime() {
        var l = SessionCodeLedger()
        _ = l.need(); l.made()
        l.drop()
        XCTAssertFalse(l.held)
        XCTAssertTrue(l.need(), "the next session never reuses the old pair")
        l.made()
        XCTAssertEqual(l.serial, 2)
    }

    func testDroppingWhenNothingWasMadeChangesNothing() {
        var l = SessionCodeLedger()
        l.drop()
        XCTAssertEqual(l, SessionCodeLedger())
        XCTAssertTrue(l.need())
    }

    func testHomeThenStartKeepsThePairAndLeavingWithoutStartingDropsIt() {
        var l = SessionCodeLedger()
        XCTAssertTrue(l.need()); l.made()          // Home's presenter panel pairs the presenter
        XCTAssertFalse(l.need(), "Start Session: the same pair, the presenter stays")
        XCTAssertEqual(l.serial, 1)
        l.drop()                                   // left Stage mode (or quit) without starting
        XCTAssertTrue(l.need(), "the next visit gets a fresh pair"); l.made()
        XCTAssertEqual(l.serial, 2)
        l.drop()                                   // End session
        l.drop()                                   // a second drop (quit after End) changes nothing
        XCTAssertFalse(l.held)
    }
}
