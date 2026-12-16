import XCTest
@testable import GreenroomTests

/// docs/specs/stage-mode.md S18.2: a network kick ends the wait that is going on, is kept when none is, and never lets a late
/// wake-up wipe the slot of a newer wait.
@MainActor
final class KickGateTests: XCTestCase {
    func testAKickWakesANapEarly() async {
        let gate = KickGate()
        let nap = Task { await gate.nap(30) }
        await Task.yield(); await Task.yield()
        gate.kick()
        let woke = await nap.value
        XCTAssertTrue(woke)
        XCTAssertFalse(gate.hasPendingKick)
    }

    func testANapThatEndsOnItsOwnIsNotAKick() async {
        let gate = KickGate()
        let woke = await gate.nap(0.01)
        XCTAssertFalse(woke)
    }

    func testAKickWithNothingWaitingIsKeptForTheNextNap() async {
        let gate = KickGate()
        gate.kick()
        XCTAssertTrue(gate.hasPendingKick)
        let woke = await gate.nap(30)
        XCTAssertTrue(woke)
        XCTAssertFalse(gate.hasPendingKick)
    }

    func testAKickWithNothingWaitingIsNotLostByTheNextCall() async {
        let gate = KickGate()
        gate.kick()
        var ran = false
        let r = await gate.interruptible { ran = true; return 1 }
        XCTAssertTrue(r.kicked)
        XCTAssertNil(r.value)
        XCTAssertFalse(ran)
        XCTAssertFalse(gate.hasPendingKick)
    }

    func testAKickCutsACallInFlight() async {
        let gate = KickGate()
        let call = Task { await gate.interruptible { () -> Int in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            return 7
        } }
        await Task.yield(); await Task.yield()
        gate.kick()
        let r = await call.value
        XCTAssertTrue(r.kicked)
        XCTAssertFalse(gate.hasPendingKick)
    }

    func testACallThatFinishesIsNotKickedAndLeavesNoSlot() async {
        let gate = KickGate()
        let r = await gate.interruptible { 5 }
        XCTAssertEqual(r.value, 5)
        XCTAssertFalse(r.kicked)
        gate.kick()
        XCTAssertTrue(gate.hasPendingKick, "no wait is going on, so the kick is kept")
    }

    func testALateWakingLoopDoesNotClearTheNewerWait() async {
        let gate = KickGate()
        // Wait A is cancelled by its owner (not a kick) while wait B has already taken the slot.
        let a = Task { await gate.nap(30) }
        await Task.yield(); await Task.yield()
        let b = Task { await gate.nap(30) }
        await Task.yield(); await Task.yield()
        a.cancel()
        _ = await a.value
        gate.kick()   // must reach B, not be stored
        XCTAssertFalse(gate.hasPendingKick)
        let woke = await b.value
        XCTAssertTrue(woke)
    }

    func testDetachCutsTheWaitWithoutAKick() async {
        let gate = KickGate()
        gate.kick()
        gate.detach()
        XCTAssertFalse(gate.hasPendingKick)
        let nap = Task { await gate.nap(30) }
        await Task.yield(); await Task.yield()
        gate.detach()
        let woke = await nap.value
        XCTAssertFalse(woke)
    }
}
