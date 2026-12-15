import XCTest

/// Spec: studio-recording R103. A function kept in a `LockedBox` and read many times must stay one closure deep:
/// a read that grows it (a reabstraction wrapper per read) overflowed the stack when it was finally called or freed.
final class LockedBoxTests: XCTestCase {

    /// Runs `body` on a thread with a small stack, the size Swift's own task threads have, and waits for it.
    private func onSmallStack(_ body: @escaping @Sendable () -> Void) {
        let done = expectation(description: "small-stack thread finished")
        let thread = Thread { body(); done.fulfill() }
        thread.stackSize = 256 * 1024
        thread.start()
        wait(for: [done], timeout: 10)
    }

    // Spec: studio-recording R103.1
    func testAFunctionReadManyTimesIsStillOneCallDeep() {
        let box = LockedBox<((Int) -> Int)?>({ $0 + 1 })
        for _ in 0..<50_000 { _ = box.load() }   // about 15 minutes of screen sound
        let result = LockedBox<Int>(0)
        onSmallStack { result.store(box.load()?(1) ?? -1) }
        XCTAssertEqual(result.load(), 2)
    }

    // Spec: studio-recording R103.1
    func testAFunctionReadManyTimesIsFreedOnASmallStack() {
        var box: LockedBox<((Int) -> Int)?>? = LockedBox<((Int) -> Int)?>({ $0 + 1 })
        for _ in 0..<50_000 { _ = box?.load() }
        let held = LockedBox<LockedBox<((Int) -> Int)?>?>(box)
        box = nil
        onSmallStack { held.store(nil) }   // the last reference goes here, as the picture's did at the end of a meeting
        XCTAssertNil(held.load())
    }

    // Spec: studio-recording R103.1
    func testStoreReplacesAndWithLockStillChangesValues() {
        let box = LockedBox<Int>(1)
        box.store(5)
        box.withLock { $0 += 1 }
        XCTAssertEqual(box.load(), 6)
    }
}
