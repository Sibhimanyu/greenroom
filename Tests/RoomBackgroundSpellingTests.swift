import XCTest

final class RoomBackgroundSpellingTests: XCTestCase {
    /// The camera spells its choices with a capital; a room kept "blur", which matched nothing, so nothing changed.
    func testARoomsBackgroundIsSpelledOneWay() throws {
        XCTAssertEqual(RoomBackground(kind: "Image", picture: "slate"), RoomBackground(kind: "image", picture: "slate"))
        let old = try JSONDecoder().decode(RoomBackground.self, from: Data(#"{"kind":"Blur","picture":""}"#.utf8))
        XCTAssertEqual(old.kind, "blur")
        for kind in CameraBackground.allCases {
            XCTAssertTrue(["normal", "blur", "image"].contains(RoomBackground(kind: kind.rawValue).kind))
        }
    }
}
