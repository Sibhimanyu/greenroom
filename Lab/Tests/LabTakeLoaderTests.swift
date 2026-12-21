import XCTest

final class LabTakeLoaderTests: XCTestCase {
    private var dir: URL!
    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("LabTakeLoaderTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func touch(_ url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: Data([0]))
    }

    func testFindsEachDevicesTracksAndTheControlRoomVoice() {
        let take = LabTakeFiles.takeURL(name: "Take 1", in: dir)
        let pixel = LabTakeFiles.layersFolder(device: "Pixel", for: take)
        touch(pixel.appendingPathComponent("screen.mp4"))
        touch(LabTakeFiles.voicesFolder(for: take).appendingPathComponent(LabTakeFiles.micVoiceFile(device: "Pixel")))
        touch(LabTakeFiles.voicesFolder(for: take).appendingPathComponent(LabTakeFiles.controlRoomVoiceFile))
        let loaded = LabTakeLoader.load(takeName: "Take 1", in: dir, deviceFolders: ["Pixel", "Missing"])
        XCTAssertEqual(loaded.devices.map(\.folderName), ["Pixel"], "a device with no files is left out")
        XCTAssertNotNil(loaded.devices[0].screenFile)
        XCTAssertNil(loaded.devices[0].cameraFile)
        XCTAssertNotNil(loaded.devices[0].micFile)
        XCTAssertNotNil(loaded.controlRoomVoice)
    }

    func testAnEmptyTakeLoadsEmpty() {
        let loaded = LabTakeLoader.load(takeName: "Take 9", in: dir, deviceFolders: ["Pixel"])
        XCTAssertTrue(loaded.devices.isEmpty); XCTAssertNil(loaded.controlRoomVoice)
    }
}
