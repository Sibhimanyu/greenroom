import XCTest

/// The browse started afresh: on its own time with a stand-in browser and clock.
final class LabBrowseRulesTests: XCTestCase {
    private final class Fake: LabBrowseRun {
        let events: LabBrowse<String>.Events
        var cancelled = false
        init(_ events: LabBrowse<String>.Events) { self.events = events }
        func cancel() { cancelled = true }
    }

    private var runs: [Fake] = []
    private var time = Date(timeIntervalSince1970: 1_000)

    private func browse() -> LabBrowse<String> {
        runs = []
        let browse = LabBrowse<String>(key: { $0 }, now: { [unowned self] in time }, make: { [unowned self] events in
            let run = Fake(events); runs.append(run); return run
        })
        browse.restart()
        return browse
    }

    private func pass(_ seconds: Int, _ browse: LabBrowse<String>) {
        for _ in 0..<seconds { time = time.addingTimeInterval(1); browse.tick() }
    }

    func testANewBrowseKeepsWhatWasSeenUntilItHasHadItsTime() {
        let b = browse()
        runs[0].events.results(["a", "b"])
        pass(10, b)
        b.restart()
        XCTAssertTrue(runs[0].cancelled)
        XCTAssertEqual(b.items, ["a", "b"])
        runs[1].events.results([])
        XCTAssertEqual(b.items, ["a", "b"], "nothing blinks")
        runs[1].events.results(["a"])
        XCTAssertEqual(b.items, ["a", "b"])
        pass(3, b)
        XCTAssertEqual(b.items, ["a", "b"])
        XCTAssertTrue(b.looking)
        pass(1, b)
        XCTAssertEqual(b.items, ["a"])
        XCTAssertFalse(b.looking)
    }

    func testItLooksAgainOnlyWhileSomethingWantedIsNotSeen() {
        let b = browse()
        b.wanted = ["a"]
        pass(14, b)
        XCTAssertEqual(runs.count, 1)
        pass(1, b)
        XCTAssertEqual(runs.count, 2)
        pass(15, b)
        XCTAssertEqual(runs.count, 3)
        runs[2].events.results(["a"])
        pass(60, b)
        XCTAssertEqual(runs.count, 3, "seen: it stops")
        b.wanted = []
        runs[2].events.results([])
        pass(60, b)
        XCTAssertEqual(runs.count, 3)
    }

    func testAnOldBrowseIsNotListenedToAndAFailedOneIsReplaced() {
        let b = browse()
        b.restart()
        runs[0].events.results(["old"])
        XCTAssertEqual(b.items, [])
        runs[1].events.failed()
        pass(15, b)
        XCTAssertEqual(runs.count, 3)
        runs[2].events.denied(true)
        XCTAssertTrue(b.denied)
        b.stop()
        XCTAssertTrue(runs[2].cancelled)
        pass(60, b)
        XCTAssertEqual(runs.count, 3)
    }

    func testAbsenceIsNotClaimedWhileLookingAndRefusalIsSaid() {
        let laptop = LabServerLaptop(place: "p", lab: "Lab", laptop: "l0", name: "Lab-01", kind: "", online: true, ready: true, why: "", until: 0, bonjour: "b0")
        XCTAssertEqual(LabLaptopRules.idleProblem(laptop, nearby: false, looking: true), .looking)
        XCTAssertEqual(LabLaptopRules.idleProblem(laptop, nearby: false), .notOnThisNetwork)
        XCTAssertEqual(LabLaptopRules.idleProblem(laptop, nearby: false, looking: true, refused: true), .localNetworkOff)
        XCTAssertNil(LabLaptopRules.idleProblem(laptop, nearby: true, looking: true))
        XCTAssertFalse(LabLaptopsRules.words(.notOnThisNetwork).contains("Join its network"))
    }
}
