import XCTest

/// Night 4, the walk of somebody new to Rooms: words and lines on the first screens.
final class RoomFirstWalkTests: XCTestCase {
    /// One name for one thing: the list's menu, the toasts and the delete question all say "room link".
    func testRoomSettingsCallsTheLinkWhatEverywhereElseDoes() {
        XCTAssertEqual(RoomSetupRules.linkRow, "Room link")
    }

    /// "Each one shows as soon as it is there" is about the parts of a layout. With the audience seeing what
    /// you see there are none listed, so the line would be about nothing.
    func testTheAudienceFootIsOnlySaidWhereThereArePartsToShow() {
        XCTAssertNil(RoomSetupRules.foot(under: .room))
        XCTAssertEqual(RoomSetupRules.foot(under: .auto), RoomSetupRules.audienceFoot)
        XCTAssertEqual(RoomSetupRules.foot(under: .parts([.sharedScreen])), RoomSetupRules.audienceFoot)
    }
}
