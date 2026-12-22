import XCTest

final class LabSessionRulesTests: XCTestCase {
    private let devices = [LabPairedDevice(id: "a", name: "A", pairedAt: 0),
                           LabPairedDevice(id: "b", name: "B", pairedAt: 0)]

    func testCreateBlockReasons() {
        let known: Set<String> = ["a", "b"]
        var draft = LabSessionDraft()
        XCTAssertEqual(LabSessionRules.createBlockReason(draft, knownDeviceIDs: known), "Give the session a name.")
        draft.name = " / : "
        XCTAssertNotNil(LabSessionRules.createBlockReason(draft, knownDeviceIDs: known), "a name of only separators is no name")
        draft.name = "Checkout"
        XCTAssertEqual(LabSessionRules.createBlockReason(draft, knownDeviceIDs: known), "Pick at least one device.")
        draft.deviceIDs = ["a", "gone"]
        XCTAssertEqual(LabSessionRules.createBlockReason(draft, knownDeviceIDs: known), "A picked device is no longer paired.")
        draft.deviceIDs = ["a", "b"]
        XCTAssertNil(LabSessionRules.createBlockReason(draft, knownDeviceIDs: known))
        draft.deviceIDs = ["a", "b", "c", "d", "e"]
        XCTAssertNotNil(LabSessionRules.createBlockReason(draft, knownDeviceIDs: Set(draft.deviceIDs)))
    }

    func testFolderNameHasNameAndDate() {
        var draft = LabSessionDraft(); draft.name = "Checkout: test"
        let name = LabSessionRules.folderName(for: draft, started: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(name.hasPrefix("Checkout- test - 19"), name)
    }

    func testFileKeepsPickOrder() {
        var draft = LabSessionDraft(); draft.name = "T"; draft.deviceIDs = ["b", "a"]
        let file = LabSessionRules.file(for: draft, devices: devices, created: Date(timeIntervalSince1970: 5))
        XCTAssertEqual(file.devices.map(\.id), ["b", "a"])
    }

}

final class LabStoresTests: XCTestCase {
    private var tmp: URL!
    override func setUp() {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lab-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    func testIdentityPathsAreLabsOwn() {
        let base = URL(fileURLWithPath: "/x")
        XCTAssertEqual(LabIdentity.supportDirectory(base: base).path, "/x/Greenroom Lab")
        XCTAssertEqual(LabIdentity.recordingsDirectory(base: base).path, "/x/Greenroom Lab")
        XCTAssertEqual(LabIdentity.bundleID, "com.sibhimanyu.greenroom.lab")
        XCTAssertTrue(LabIdentity.keychainPrefix.hasPrefix("com.sibhimanyu.greenroom.lab"))
    }

    func testDeviceStoreRoundTrip() {
        let store = LabDeviceStore(directory: tmp)
        XCTAssertEqual(store.load(), [])
        let d = [LabPairedDevice(id: "a", name: "A", pairedAt: 1)]
        XCTAssertTrue(store.save(d))
        XCTAssertEqual(store.load(), d)
    }

    func testCreateWritesFolderAndListFindsIt() {
        let devices = [LabPairedDevice(id: "a", name: "A", pairedAt: 0)]
        let store = LabSessionStore(root: tmp)
        XCTAssertEqual(store.list(), [])
        var draft = LabSessionDraft(); draft.name = "Checkout"; draft.deviceIDs = ["a"]
        guard case .success(let made) = store.create(draft, devices: devices, now: Date(timeIntervalSince1970: 1_000)) else {
            return XCTFail("create failed")
        }
        let folder = tmp.appendingPathComponent(made.folderName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("session.json").path))
        XCTAssertEqual(SessionMetadata.load(in: folder).kind, "lab")
        let listed = store.list()
        XCTAssertEqual(listed.map(\.title), ["Checkout"])
        XCTAssertEqual(listed.first?.deviceCount, 1)
    }

    /// A session made before tasks were removed still opens; saving it again drops them.
    func testASessionFileWithTasksStillLoadsAndSaves() throws {
        let folder = tmp.appendingPathComponent("Old")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = #"{"version":1,"name":"Old","createdAt":"2026-12-01T10:00:00Z","devices":[{"id":"a","name":"A"}],"tasks":[{"id":"t1","title":"Pay"}]}"#
        try Data(old.utf8).write(to: folder.appendingPathComponent(LabSessionRules.sessionFileName))
        let store = LabSessionStore(root: tmp)
        var file = try XCTUnwrap(store.file(in: "Old"))
        XCTAssertEqual(file.devices.map(\.id), ["a"])
        file.devices.append(LabSessionDevice(id: "b", name: "B", label: "Tester 2"))
        XCTAssertTrue(store.save(file, in: "Old"))
        XCTAssertEqual(store.file(in: "Old")?.devices.map(\.id), ["a", "b"])
    }

    func testSameNameTwiceMakesTwoFolders() {
        let devices = [LabPairedDevice(id: "a", name: "A", pairedAt: 0)]
        let store = LabSessionStore(root: tmp)
        var draft = LabSessionDraft(); draft.name = "Same"; draft.deviceIDs = ["a"]
        let now = Date(timeIntervalSince1970: 1_000)
        _ = store.create(draft, devices: devices, now: now)
        _ = store.create(draft, devices: devices, now: now)
        XCTAssertEqual(store.list().count, 2)
    }

    func testCreateRefusesAnIncompleteDraft() {
        let store = LabSessionStore(root: tmp)
        XCTAssertEqual(store.create(LabSessionDraft(), devices: []), .failure(.blocked("Give the session a name.")))
        XCTAssertEqual(store.list(), [])
    }

    func testFolderWithoutLabFileIsNotListed() throws {
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("Other"), withIntermediateDirectories: true)
        XCTAssertEqual(LabSessionStore(root: tmp).list(), [])
    }
}
