import XCTest

/// Night 3: what is no longer asked of the Mac on every beat, and the ways it is still asked at once.
final class RoomIdleWorkTests: XCTestCase {
    /// With nothing shared the watch looks at no other fact, so none is read.
    func testNothingElseCountsWhileNothingIsShared() {
        var watch = RoomShareWatch()
        _ = watch.follow(RoomShareWatch.Facts(asked: true, live: true, display: "a", connected: ["a"]), at: 1)
        var bare = watch
        let full = watch.follow(RoomShareWatch.Facts(asked: false, live: true, asleep: true, permissionLost: true,
                                                     display: "a", connected: []), at: 2)
        XCTAssertEqual(full, bare.follow(RoomShareWatch.Facts(), at: 2))
        XCTAssertEqual(watch, bare)
    }
}
