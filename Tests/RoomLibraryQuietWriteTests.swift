import XCTest

/// rooms.json is written only when what it says changes, and always when the file is not there or says something else.
final class RoomLibraryQuietWriteTests: XCTestCase {

    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("rooms.json") }
    private var backup: URL { folder.appendingPathComponent("rooms.backup.json") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-quiet-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// An atomic write makes a new file, so the same inode means nothing was written.
    private func inode(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? Int
    }

    /// A library with two changes made, so both files are there and differ.
    private func changed() throws -> (RoomLibrary, UUID) {
        var library = RoomLibrary(folder: folder, firstName: "My room")
        let id = try XCTUnwrap(library.rooms.first).id
        library.update(id) { $0.name = "One" }
        library.update(id) { $0.name = "Two" }
        return (library, id)
    }

    func testAChangeThatChangesNothingWritesNeitherFile() throws {
        var (library, id) = try changed()
        let before = (inode(file), inode(backup))
        let kept = try Data(contentsOf: backup)
        library.update(id) { $0.name = "Two" }
        XCTAssertTrue(library.save())
        XCTAssertEqual(inode(file), before.0)
        XCTAssertEqual(inode(backup), before.1)
        XCTAssertEqual(try Data(contentsOf: backup), kept, "the backup still holds what was there before the last change")
    }

    func testARealChangeWritesBoth() throws {
        var (library, id) = try changed()
        let was = try Data(contentsOf: file)
        library.update(id) { $0.name = "Three" }
        XCTAssertNotEqual(try Data(contentsOf: file), was)
        XCTAssertEqual(try Data(contentsOf: backup), was)
    }

    func testAMissingFileIsWrittenThoughNothingChanged() throws {
        var (library, id) = try changed()
        let was = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)
        library.update(id) { _ in }
        XCTAssertEqual(try Data(contentsOf: file), was)
    }

    func testAFileThatSaysSomethingElseIsWrittenAgain() throws {
        var (library, id) = try changed()
        try Data("not json".utf8).write(to: file)
        library.update(id) { _ in }
        XCTAssertEqual(RoomLibrary(folder: folder, firstName: "My room").rooms.map(\.name), ["Two"])
    }

    func testAMissingBackupIsMadeAgain() throws {
        var (library, id) = try changed()
        try FileManager.default.removeItem(at: backup)
        library.update(id) { _ in }
        XCTAssertEqual(try Data(contentsOf: backup), try Data(contentsOf: file))
    }
}
