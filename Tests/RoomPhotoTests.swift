import XCTest

/// A room\u{2019}s photo is the web\u{2019}s: both read server/questions/test/room-photos.json.
final class RoomPhotoTests: XCTestCase {
    private struct Case: Decodable {
        let id: String?
        let fields: [String: RoomJSON]?
        let photo: String?
        let taken: [String]?
        let next: String?
    }

    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    func testTheTableTheWebReadsToo() throws {
        let file = repo.appendingPathComponent("server/questions/test/room-photos.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: file))
        XCTAssertGreaterThan(cases.count, 10)
        for one in cases {
            if let taken = one.taken {
                XCTAssertEqual(RoomArtRules.fewest(taken), one.next, "\(taken)")
                continue
            }
            let id = try XCTUnwrap(one.id), fields = try XCTUnwrap(one.fields)
            let photo = RoomWebCard.photo(id: id, recordingLayout: fields["recordingLayout"]?.word,
                                          shareOnOpen: fields["shareOnOpen"]?.flag == true, picture: fields["picture"]?.word)
            XCTAssertEqual(photo, one.photo, "\(id) \(fields)")
        }
    }

    /// A room here goes by what its card says, so it and the web\u{2019}s card of it cannot differ.
    func testARoomGoesByItsCard() {
        var room = SavedRoom(name: "Physics")
        for mode in [RoomRecordingMode.auto, .justMe, .screenOnly, .sideBySide, .everyone, .screenAndSpeaker, .activeSpeaker] {
            var setup = RoomSetup()
            setup.recordingLayout = mode
            room.setup = setup
            let fields = RoomWebCard.make(room).fields
            XCTAssertEqual(RoomWebCard.photo(of: room),
                           RoomWebCard.photo(id: room.id.uuidString, recordingLayout: fields["recordingLayout"]?.word,
                                             shareOnOpen: fields["shareOnOpen"]?.flag == true), mode.kept)
        }
    }

    func testEveryPhotoIsThere() {
        for name in RoomWebCard.photos {
            for folder in ["App/Pictures", "server/short-link/site/shared/pictures"] {
                XCTAssertTrue(FileManager.default.fileExists(atPath: repo.appendingPathComponent("\(folder)/\(name).jpg").path),
                              "\(folder)/\(name)")
            }
        }
    }
}
