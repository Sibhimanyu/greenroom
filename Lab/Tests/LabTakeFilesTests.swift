import XCTest

final class LabTakeFilesTests: XCTestCase {
    /// Every per-device name, live and final, for names an extension cannot carry; no two machines share a file.
    func testEveryDeviceHasItsOwnFilesWhateverItIsCalled() {
        let take = URL(fileURLWithPath: "/tmp/A session/Take 1.mp4")
        func files(_ d: String) -> [String] {
            [LabTakeFiles.eventsURL(device: d, for: take),
             LabTakeFiles.pointerURL(device: d, for: take), LabTakeFiles.pointerURL(device: d, for: take, live: true),
             LabTakeFiles.webURL(device: d, for: take), LabTakeFiles.webURL(device: d, for: take, live: true),
             LabTakeFiles.activityURL(device: d, for: take), LabTakeFiles.activityURL(device: d, for: take, live: true),
             LabTakeFiles.gazeURL(device: d, for: take), LabTakeFiles.screensURL(device: d, for: take),
             LabTakeFiles.newbieURL(device: d, for: take)].map(\.lastPathComponent)
        }
        let suffixes = ["events.json", "pointer.json", "pointer.jsonl", "web.json", "web.jsonl", "activity.json", "activity.jsonl",
                        "gaze.json", "screens.json", "newbie.json"]
        let names = ["This Mac", "Other Mac", "Lab Mac (2)", "v1.2 build", "a.b", "a", "QA Mac \u{1F389}", "Priya\u{2019}s Mac"]
        var all: [String] = []
        for name in names {
            XCTAssertEqual(files(name), suffixes.map { "Take 1.\(name).\($0)" })
            all += files(name)
        }
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertEqual(LabTakeFiles.pointerURL(device: "This Mac", for: take).deletingLastPathComponent().path, "/tmp/A session")
    }

    private let session = URL(fileURLWithPath: "/tmp/Greenroom Lab/Session A", isDirectory: true)

    func testSidecarsSitBesideTheVirtualTake() {
        let take = LabTakeFiles.takeURL(name: "Take 2", in: session)
        XCTAssertEqual(take.lastPathComponent, "Take 2.mp4")
        XCTAssertEqual(LabTakeFiles.url(.eventsLines, for: take).lastPathComponent, "Take 2.lab.jsonl")
        XCTAssertEqual(LabTakeFiles.url(.eventsJSON, for: take).lastPathComponent, "Take 2.lab.json")
        XCTAssertEqual(LabTakeFiles.eventsURL(device: "Pixel", for: take).lastPathComponent, "Take 2.Pixel.events.json")
    }

    func testLayersGoInOneFolderPerDevice() {
        let take = LabTakeFiles.takeURL(name: "Take 1", in: session)
        let url = LabTakeFiles.layersFolder(device: "Pixel", for: take)
        XCTAssertEqual(url.deletingLastPathComponent(), LabTakeFiles.layersFolder(for: take))
        XCTAssertEqual(url.lastPathComponent, "Pixel")
    }

    func testFolderNamesAreSafeAndUnique() {
        let names = LabTakeFiles.folderNames(for: ["Pixel 7", "Pixel 7", "a/b"])
        XCTAssertEqual(Set(names).count, 3)
        XCTAssertFalse(names.contains { $0.contains("/") })
    }

    func testVoiceFileNames() {
        XCTAssertEqual(LabTakeFiles.micVoiceName(device: "Pixel"), "Pixel mic")
        XCTAssertEqual(LabTakeFiles.micVoiceFile(device: "Pixel"), "Pixel mic.m4a")
        XCTAssertEqual(LabTakeFiles.controlRoomVoiceFile, "Control room.m4a")
    }

    func testTakeNumbering() {
        XCTAssertEqual(LabTakeRules.nextTakeName(existing: []), "Take 1")
        XCTAssertEqual(LabTakeRules.nextTakeName(existing: ["Take 1", "Take 4"]), "Take 5")
        XCTAssertEqual(LabTakeRules.number(of: "Take 12"), 12)
        XCTAssertNil(LabTakeRules.number(of: "notes"))
    }

    func testTakeNamesFromFolderListing() {
        let names = ["Take 2.lab.json", "Take 1 layers", "Take 1.lab.jsonl", "notes.jsonl", "session.json", "Take 2 voices"]
        XCTAssertEqual(LabTakeRules.takeNames(inFolderNames: names), ["Take 1", "Take 2"])
    }

    func testDeviceFoldersIgnoreHiddenFiles() {
        XCTAssertTrue(LabTakeRules.isDeviceFolder("Pixel"))
        XCTAssertFalse(LabTakeRules.isDeviceFolder(".DS_Store"))
    }
}
