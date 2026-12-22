import XCTest
@testable import GreenroomTests

/// docs/specs/stage-webrtc.md S28: several presenters, one on air, a hot switch.
final class HotSwitchRulesTests: XCTestCase {
    private typealias R = HotSwitchRules

    func testSlotsAndTheirWordsRoundTrip() {
        XCTAssertEqual(R.role(slot: 1), "presenter")
        XCTAssertEqual(R.role(slot: 2), "presenter2")
        XCTAssertEqual(R.role(slot: 4), "presenter4")
        for n in 1...4 { XCTAssertEqual(R.slot(role: R.role(slot: n)), n) }
        for bad in ["host", "hop", "presenter0", "presenter1", "presenter5", "presenterX", ""] { XCTAssertNil(R.slot(role: bad), bad) }
    }

    func testSeveralInEveryRoomScreenMode() {
        for place in [HopRules.Place.presenterLaptop, .thisMac, .hopDevice] { XCTAssertTrue(R.allowsSeveral(place: place)) }
    }

    func testAllowTakesTheLowestFreeSlotAndStandsByInEveryMode() {
        XCTAssertEqual(R.slotForAllow(place: .thisMac, occupied: []), 1)
        XCTAssertEqual(R.slotForAllow(place: .thisMac, occupied: [1, 3]), 2)
        XCTAssertEqual(R.slotForAllow(place: .hopDevice, occupied: [1, 2, 3]), 4)
        XCTAssertNil(R.slotForAllow(place: .thisMac, occupied: [1, 2, 3, 4]))
        XCTAssertEqual(R.slotForAllow(place: .presenterLaptop, occupied: [1]), 2, "the laptop mode no longer replaces slot 1")
        XCTAssertNil(R.slotForAllow(place: .presenterLaptop, occupied: [1, 2, 3, 4]))
        XCTAssertEqual(R.onAirAfterJoin(current: 1, joined: 2, others: [1]), 1, "the second one stands by; nothing switches by itself")
    }

    func testAllowTitleSaysTheSlotWhenItMatters() {
        XCTAssertEqual(R.allowTitle(place: .thisMac, occupied: []), "Allow")
        XCTAssertEqual(R.allowTitle(place: .thisMac, occupied: [1]), "Allow as presenter 2")
        XCTAssertEqual(R.allowTitle(place: .presenterLaptop, occupied: [1]), "Allow as presenter 2")
        XCTAssertEqual(R.allowTitle(place: .thisMac, occupied: [1, 2, 3, 4]), R.fullTitle)
    }

    func testOnAirAfterJoinLeaveAndPick() {
        XCTAssertEqual(R.onAirAfterJoin(current: nil, joined: 1, others: []), 1)
        XCTAssertEqual(R.onAirAfterJoin(current: 2, joined: 2, others: [1, 2]), 2, "the one on air reloading stays on air")
        XCTAssertNil(R.onAirAfterJoin(current: nil, joined: 3, others: [2]), "the on-air one left; the host picks")
        XCTAssertEqual(R.onAirAfterJoin(current: nil, joined: 2, others: [2]), 2, "the only one back from a reload")
        XCTAssertNil(R.onAirAfterLeave(current: 1, left: 1))
        XCTAssertEqual(R.onAirAfterLeave(current: 1, left: 2), 1)
        XCTAssertNil(R.onAirAfterLeave(current: nil, left: 2))
        XCTAssertEqual(R.onAirAfterPick(current: 1, picked: 3, inRoom: [1, 3]), 3)
        XCTAssertEqual(R.onAirAfterPick(current: 1, picked: 4, inRoom: [1, 3]), 1)
        XCTAssertEqual(R.onAirAfterPick(current: nil, picked: 3, inRoom: [3]), 3)
    }

    func testCapsStandbyIsAlwaysSaid() {
        XCTAssertEqual(R.standbyFlag(slot: 1, onAir: 1, place: .presenterLaptop), false)
        XCTAssertEqual(R.standbyFlag(slot: 2, onAir: 1, place: .presenterLaptop), true)
        XCTAssertEqual(R.standbyFlag(slot: 1, onAir: 1, place: .thisMac), false)
        XCTAssertEqual(R.standbyFlag(slot: 2, onAir: 1, place: .hopDevice), true)
        XCTAssertEqual(R.standbyFlag(slot: 2, onAir: nil, place: .thisMac), true, "nobody on air: everyone stands by")
    }

    func testTheCableHintShowsOnlyForTwoLaptops() {
        XCTAssertEqual(R.laptopHint(place: .presenterLaptop, presenterCount: 2),
                       "Two presenters on laptops: the audience screen goes dark while cables are swapped. Hop device or This Mac switch without a gap.")
        XCTAssertNil(R.laptopHint(place: .presenterLaptop, presenterCount: 1))
        XCTAssertNil(R.laptopHint(place: .thisMac, presenterCount: 3))
        XCTAssertNil(R.laptopHint(place: .hopDevice, presenterCount: 2))
    }

    func testStandbyLabelSaysNothingIsInTheRecording() {
        XCTAssertEqual(R.standingByWord, "Standby \u{00B7} not in the recording")
    }

    func testTilesAreInSlotOrderNamedAndOneIsOnAir() {
        let tiles = R.tiles([.init(slot: 3, name: "Lena"), .init(slot: 1, name: " Priya "), .init(slot: 2, name: "")], onAir: 1)
        XCTAssertEqual(tiles.map(\.slot), [1, 2, 3])
        XCTAssertEqual(tiles.map(\.title), ["Priya", "Presenter 2", "Lena"])
        XCTAssertEqual(tiles.map(\.onAir), [true, false, false])
        XCTAssertEqual(tiles.map(\.standby), [false, true, true])
    }

    func testNumberKeysPickSlotsOneToFour() {
        XCTAssertEqual(R.slot(forKey: "1"), 1)
        XCTAssertEqual(R.slot(forKey: "4"), 4)
        XCTAssertNil(R.slot(forKey: "5"))
        XCTAssertNil(R.slot(forKey: "a"))
    }
}
