import XCTest

/// The crash of 27 December 2026: the warm-up and a live camera were inside Apple's person finding together.
final class PersonFindingTurnTests: XCTestCase {

    func testNeverTwoAtOnce() {
        let turn = PersonFindingTurn()
        let count = NSLock()
        var inside = 0, most = 0, runs = 0
        func find() {
            count.withLock { inside += 1; most = max(most, inside); runs += 1 }
            usleep(500)
            count.withLock { inside -= 1 }
        }
        XCTAssertTrue(turn.beginWarmUp())
        DispatchQueue.concurrentPerform(iterations: 40) { i in
            if i == 0 { turn.warmUp { find() } } else { _ = turn.live { () -> Int? in find(); return 1 } }
        }
        _ = turn.live { () -> Int? in find(); return 1 }
        XCTAssertEqual(most, 1)
        XCTAssertGreaterThanOrEqual(runs, 2)
    }

    func testALiveFrameGoesWithoutWhileTheModelLoads() {
        let turn = PersonFindingTurn()
        XCTAssertEqual(turn.live { 1 }, 1, "nobody asked for a warm-up")
        XCTAssertTrue(turn.beginWarmUp())
        XCTAssertNil(turn.live { 1 }, "asked for, not started yet")
        turn.warmUp { XCTAssertNil(turn.live { 1 }, "loading: the frame must not wait") }
        XCTAssertEqual(turn.live { 1 }, 1)
        XCTAssertFalse(turn.beginWarmUp(), "once is enough")
    }

    /// A new use of the finding has to take its turn as well.
    func testEveryUseTakesItsTurn() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App")
        var users: Set<String> = []
        for case let file as URL in try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        where file.pathExtension == "swift" && file.lastPathComponent != "PersonFindingTurn.swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            guard text.contains("= VNGeneratePersonSegmentationRequest(") else { continue }
            users.insert(file.lastPathComponent)
            XCTAssertTrue(text.contains("PersonFindingTurn.shared."), file.lastPathComponent)
        }
        XCTAssertEqual(users, ["CameraEffects.swift", "PersonFinder.swift"])
    }
}
