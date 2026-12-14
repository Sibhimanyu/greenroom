import XCTest

// Spec: studio-recording R86 (the screen's sound runs on its own lane with room to work)
final class SoundLaneTests: XCTestCase {
    func testWorkRunsInOrderOffTheCallersThread() {
        let lane = SoundLane(name: "test.sound", stackSize: 1 << 20)
        let done = expectation(description: "all ran")
        let lock = NSLock()
        var seen: [Int] = []
        let caller = Thread.current
        for i in 0..<200 {
            lane.async {
                XCTAssertFalse(Thread.current === caller)
                lock.lock(); seen.append(i); let count = seen.count; lock.unlock()
                if count == 200 { done.fulfill() }
            }
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(seen, Array(0..<200))
        lane.stop()
    }

    func testTheLaneHasTheRoomItWasGiven() {
        let lane = SoundLane(name: "test.sound", stackSize: 8 << 20)
        let done = expectation(description: "ran")
        var size = 0
        lane.async { size = Thread.current.stackSize; done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertGreaterThanOrEqual(size, 8 << 20)
        lane.stop()
    }

    func testNothingRunsAfterStop() {
        let lane = SoundLane(name: "test.sound", stackSize: 1 << 20)
        lane.stop()
        let ran = expectation(description: "never runs")
        ran.isInverted = true
        lane.async { ran.fulfill() }
        wait(for: [ran], timeout: 0.3)
    }
}
