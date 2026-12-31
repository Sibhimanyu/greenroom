import XCTest

/// Day 27, the host's Mac is gone: what a crash left is used again, closed or left alone.
@MainActor
final class RoomLeftoverTests: XCTestCase {
    private typealias Rules = RoomLeftoverRules

    private final class Mac {
        var secret: String?
        var alive: Date?
        var closed: [String] = []
        var now = Date(timeIntervalSince1970: 1_000_000)
        var waits: [TimeInterval] = []

        /// A launch of the app over what the last one left.
        @MainActor func launch() -> RoomLeftovers {
            RoomLeftovers(secret: secret, setSecret: { self.secret = $0 }, alive: alive, setAlive: { self.alive = $0 },
                          close: { self.closed.append($0.code) }, now: { self.now },
                          wait: { seconds in
                              if seconds == RoomLeftoverRules.beat { try? await Task.sleep(nanoseconds: 3_600_000_000_000); return }
                              self.waits.append(seconds); self.now += seconds
                          })
        }

        /// An open room with codes, then the Mac dies `quiet` seconds ago.
        @MainActor func crashed(quiet: TimeInterval) -> RoomLeftovers {
            let first = launch()
            first.opening("a")
            first.asked(laptop: true)
            first.made(code: "111111", hostKey: "k", teamCode: "222222")
            first.asked(crew: true)
            now += quiet
            return launch()
        }
    }

    private func leftover(_ now: Date) -> Rules.Leftover {
        Rules.Leftover(room: "a", code: "111111", hostKey: "k", teamCode: "222222", lastAlive: now)
    }

    func testTheRules() {
        let now = Date(timeIntervalSince1970: 0), l = leftover(now)
        XCTAssertEqual(Rules.step(nil, opening: "a", now: now), .nothing)
        XCTAssertEqual(Rules.step(l, opening: "a", now: now + 599), .reuse)
        XCTAssertEqual(Rules.step(l, opening: "a", now: now + 600), .closeOld)
        XCTAssertEqual(Rules.step(l, opening: "b", now: now + 1), .closeOld)
        XCTAssertEqual(Rules.step(l, opening: "a", now: now + 1, answer: .refused), .closeOld)
        XCTAssertEqual(Rules.step(l, opening: "a", now: now + 1, answer: .unreachable), .reuse)
        XCTAssertEqual(Rules.step(l, opening: "a", now: now + 900, answer: .accepted), .reuse)
        XCTAssertEqual(Rules.step(l, opening: nil, now: now + 599), .nothing)
        XCTAssertEqual(Rules.step(l, opening: nil, now: now + 600), .closeOld)
        XCTAssertEqual(Rules.wait(l, now: now + 500), 100)
    }

    func testTheSameRoomWithinTenMinutesTakesTheCodesAndWhatItHadAskedFor() {
        let mac = Mac(), app = mac.crashed(quiet: 300)
        XCTAssertTrue(app.opening("a"))
        XCTAssertTrue(app.toCarryOn.laptop && app.toCarryOn.crew)
        let had = app.take()
        XCTAssertEqual([had?.code, had?.hostKey, had?.teamCode], ["111111", "k", "222222"])
        XCTAssertEqual(mac.closed, [])
    }

    func testAnotherRoomClosesTheOldOne() {
        let mac = Mac(), app = mac.crashed(quiet: 30)
        XCTAssertFalse(app.opening("b"))
        XCTAssertNil(app.take())
        XCTAssertEqual(mac.closed, ["111111"])
        XCTAssertNil(mac.secret)
    }

    func testLaterThanTenMinutesClosesTheOldOne() {
        let mac = Mac(), app = mac.crashed(quiet: 601)
        XCTAssertFalse(app.opening("a"))
        XCTAssertNil(app.take())
        XCTAssertEqual(mac.closed, ["111111"])
    }

    func testAServiceThatRefusesEndsIt() {
        let mac = Mac(), app = mac.crashed(quiet: 30)
        app.opening("a")
        _ = app.take()
        app.refused(code: "111111")
        XCTAssertEqual(mac.closed, ["111111"])
        XCTAssertNil(app.take())
    }

    func testWithNoRoomOpenedItIsClosedWhenItsTenMinutesAreUp() async {
        let mac = Mac(), app = mac.crashed(quiet: 200)
        await app.launched()?.value
        XCTAssertEqual(mac.waits, [400])
        XCTAssertEqual(mac.closed, ["111111"])
        XCTAssertNil(mac.secret)
    }

    func testARoomOpenedBeforeThenIsLeftToIt() async {
        let mac = Mac(), app = mac.crashed(quiet: 200)
        app.opening("a")
        await app.launched()?.value
        XCTAssertEqual(mac.closed, [])
    }

    func testTheBeatMovesLastAliveForTheNextLaunch() {
        let mac = Mac(), app = mac.launch()
        app.opening("a")
        app.made(code: "111111", hostKey: "k", teamCode: "222222")
        mac.now += 3600
        app.beat()
        mac.now += 60
        XCTAssertTrue(mac.launch().opening("a"))
    }

    func testANormalCloseOrQuitLeavesNothing() {
        let mac = Mac(), app = mac.launch()
        app.opening("a")
        app.made(code: "111111", hostKey: "k", teamCode: "222222")
        app.ended(code: "111111")
        app.roomClosed()
        XCTAssertNil(mac.secret)
        XCTAssertNil(mac.alive)
        XCTAssertEqual(mac.closed, [])   // the usual close call is the service's own
    }

    func testClosingARoomThatNeverUsedTheCarriedCodesClosesThem() {
        let mac = Mac(), app = mac.crashed(quiet: 30)
        app.opening("a")
        app.roomClosed()
        XCTAssertEqual(mac.closed, ["111111"])
    }

    func testARoomThatFailedToOpenTouchesNothing() {
        let mac = Mac(), app = mac.crashed(quiet: 30)
        app.roomClosed()
        XCTAssertEqual(mac.closed, [])
        XCTAssertNotNil(mac.secret)
    }
}
