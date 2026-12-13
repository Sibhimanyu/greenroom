import XCTest

/// The camera state (meeting-setup R1): app-wide, kept by `MeetingSetupStore`, not by any workspace (layouts-builder R50).
/// An older file's per-workspace state is dropped when the library loads (`MeetingSetupStoreTests` covers the one-time move).
final class LayoutCameraStateTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "layout-camera-state-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    // Spec: layouts-builder R50.1: a workspace has no camera state, and a file that has one loads without it.
    func testAWorkspaceHasNoCameraState() throws {
        let t = LayoutTemplate(name: "A")
        let written = try XCTUnwrap(String(data: JSONEncoder().encode(t), encoding: .utf8))
        XCTAssertFalse(written.contains("cameraState"))
        let old = Data(#"{"name":"X","cameraState":"onlyEveryone"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(LayoutTemplate.self, from: old).name, "X")
    }

    // Spec: meeting-setup R1.2: the two old keys read as one state, and a missing key means what it always did.
    func testTheOldKeysReadAsOneState() {
        XCTAssertEqual(CameraState.migrated(noCamera: true, shownOnMyScreen: false), .off)
        XCTAssertEqual(CameraState.migrated(noCamera: nil, shownOnMyScreen: nil), .everyoneAndMe)
    }

    // Spec: layouts-builder R50.2: the state is saved on its own key, and Restore original on a built-in never touches it.
    func testTheStateLivesInTheStoreAndRestoreOriginalLeavesItAlone() throws {
        let d = defaults()
        let fallback = MeetingSetup.Values(cameraState: .everyoneAndMe, cameraPiece: LayoutCamera(), share: ShareTarget())
        var values = fallback
        values.cameraState = .off
        MeetingSetupStore.save(values, settings: [.cameraState], to: d)
        var lib = LayoutLibrary(templates: LayoutLibrary.builtIns())
        let raj = try XCTUnwrap(lib.templates.first { $0.starter == LayoutLibrary.rajMode })
        XCTAssertTrue(lib.restoreOriginal(raj.id))
        XCTAssertEqual(MeetingSetupStore.load(from: d, fallback: fallback).cameraState, .off)
    }

    // MARK: Settings file (R1.3)

    // Spec: layouts-builder R50.2: the settings file's library carries no camera state; the old app-wide key is never written.
    func testTheSettingsFileCarriesNoStateInsideTheLayouts() throws {
        var t = SettingsTransfer()
        t.layoutLibrary = LayoutLibrary(templates: [LayoutTemplate(name: "A")])
        let data = try JSONEncoder().encode(t)
        XCTAssertFalse(String(data: data, encoding: .utf8)!.contains("cameraState"))
        let back = try JSONDecoder().decode(SettingsTransfer.self, from: data)
        XCTAssertNil(back.cameraShownOnMyScreen, "the old app-wide key is never written")
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertNil(object?["cameraShownOnMyScreen"])
    }

    // Spec: meeting-setup R1.3: an old file's two keys read as one state; what it omits keeps this Mac's.
    func testAnOldFileOmittingTheValueUsesThisMacsState() {
        XCTAssertEqual(SettingsImportRules.oldCameraState(noCamera: true, shownOnMyScreen: false, fallback: .everyoneAndMe), .off)
        XCTAssertEqual(SettingsImportRules.oldCameraState(noCamera: nil, shownOnMyScreen: nil, fallback: .onlyMe), .onlyMe)
        XCTAssertEqual(SettingsImportRules.oldCameraState(noCamera: false, shownOnMyScreen: nil, fallback: .onlyMe), .everyoneAndMe)
    }

    // Spec: meeting-setup R1.3: an old file's camera piece is laid over this Mac's; what it omits keeps this Mac's.
    func testAnOldFilesCameraPieceIsLaidOverThisMacs() throws {
        let json = #"{"webcamShape":"cutout","bubbleWidthFraction":0.3,"cutoutHeightFraction":0.45,"cutoutRightInset":0.07}"#
        let t = try JSONDecoder().decode(SettingsTransfer.self, from: Data(json.utf8))
        var base = LayoutCamera(); base.bottomInset = 0.11
        let out = SettingsImportRules.applyingOldCameraPiece(to: base, from: t)
        XCTAssertEqual(out.shape, .cutout)
        XCTAssertEqual(out.widthFraction, 0.3)
        XCTAssertEqual(out.cutoutHeightFraction, 0.45)
        XCTAssertEqual(out.cutoutRightInset, 0.07)
        XCTAssertEqual(out.bottomInset, 0.11, "what the file omits keeps the base")
        XCTAssertEqual(SettingsImportRules.applyingOldCameraPiece(to: base, from: SettingsTransfer()), base)
    }

    // Spec: meeting-setup R1.3: the old key is import-only in the catalog.
    func testTheOldKeyIsImportOnly() {
        let entry = SettingsCatalog.entries.first { $0.key == "cameraShownOnMyScreen" }
        XCTAssertEqual(entry?.disposition, .importOnly(transferKey: "cameraShownOnMyScreen"))
    }
}
