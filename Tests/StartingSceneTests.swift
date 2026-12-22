import XCTest

// Spec: studio-recording R72 (the scene a recording starts on is ONE saved id)
final class StartingSceneTests: XCTestCase {
    private func custom(_ id: String, _ name: String) -> ShotDesign {
        ShotDesign(id: id, name: name, boxes: [ShotBox(role: .myCamera, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5))])
    }
    private func suite() -> UserDefaults {
        let name = "StartingSceneTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    // MARK: resolve and fall back

    func testResolveKeepsAKnownIdAndFallsBackToMe() {
        let lib = ShotLibrary(saved: [custom("custom-a", "Talk")])
        XCTAssertEqual(StartingScene.resolve("custom-a", library: lib), "custom-a")
        XCTAssertEqual(StartingScene.resolve(ShotBuiltIns.everyoneID, library: lib), ShotBuiltIns.everyoneID)
        XCTAssertEqual(StartingScene.resolve("custom-gone", library: lib), ShotBuiltIns.myStageID, "an id from another Mac")
        XCTAssertEqual(StartingScene.resolve("", library: lib), ShotBuiltIns.myStageID)
        XCTAssertEqual(StartingScene.design("custom-gone", library: lib)?.id, ShotBuiltIns.myStageID)
    }

    func testTheNameIsTheScenesOwnName() {
        let lib = ShotLibrary(saved: [custom("custom-a", "Talk")])
        XCTAssertEqual(StartingScene.name("custom-a", library: lib), "Talk")
        XCTAssertEqual(StartingScene.name("gone", library: lib), "Me")
        XCTAssertEqual(StartingScene.name(ShotBuiltIns.shareCameraID, library: lib), "Share + camera")
    }

    // Spec: studio-recording R73: the starting scene goes on air as its own design, edited or not; there is no legacy mapping.
    func testTheStartingSceneGoesOnAirAsItsDesign() {
        var lib = ShotLibrary(saved: [custom("custom-a", "Talk")])
        for id in [ShotBuiltIns.activeSpeakerID, ShotBuiltIns.sideBySideID, ShotBuiltIns.shareCameraID, "custom-a"] {
            XCTAssertEqual(StartingScene.shot(id, library: lib).design, lib.design(id), id)
            XCTAssertTrue(StartingScene.shot(id, library: lib).cast.isEmpty, id)
        }
        XCTAssertEqual(StartingScene.shot("gone", library: lib), .myStage, "an unknown id falls back to Me")
        var edited = ShotBuiltIns.all.first { $0.id == ShotBuiltIns.everyoneID }!
        edited.name = "Everyone, mine"
        lib.save(edited)
        XCTAssertEqual(StartingScene.shot(ShotBuiltIns.everyoneID, library: lib).design.name, "Everyone, mine")
    }

    // MARK: migration from the two old keys

    func testMigrationFromTheOldKeysInEveryCombination() {
        let lib = ShotLibrary(saved: [custom("custom-a", "Talk")])
        // neither
        XCTAssertEqual(StartingScene.migrated(lookID: "", legacyShot: nil, library: lib), ShotBuiltIns.myStageID)
        // legacy shot only
        XCTAssertEqual(StartingScene.migrated(lookID: "", legacyShot: "everyone", library: lib), ShotBuiltIns.everyoneID)
        XCTAssertEqual(StartingScene.migrated(lookID: "", legacyShot: "shareAndCamera", library: lib), ShotBuiltIns.shareCameraID)
        // look id only
        XCTAssertEqual(StartingScene.migrated(lookID: "custom-a", legacyShot: nil, library: lib), "custom-a")
        // both: the look wins while it exists, else the legacy shot (exactly what startsHereID did)
        XCTAssertEqual(StartingScene.migrated(lookID: "custom-a", legacyShot: "everyone", library: lib), "custom-a")
        XCTAssertEqual(StartingScene.migrated(lookID: "custom-gone", legacyShot: "activeSpeaker", library: lib), ShotBuiltIns.activeSpeakerID)
        // an unreadable legacy value is Me
        XCTAssertEqual(StartingScene.migrated(lookID: "", legacyShot: "onePerson", library: lib), ShotBuiltIns.myStageID)
    }

    func testLoadMigratesFromTheOldKeysInTheStore() {
        let d = suite()
        XCTAssertEqual(StartingScene.load(from: d), ShotBuiltIns.myStageID, "a fresh Mac starts on Me")
        d.set("everyone", forKey: "startingShot")
        XCTAssertEqual(StartingScene.load(from: d), ShotBuiltIns.everyoneID, "legacy shot only")
        SavedSettings.shotDesigns.save([custom("custom-a", "Talk")], to: d)
        d.set("custom-a", forKey: "startingLookID")
        XCTAssertEqual(StartingScene.load(from: d), "custom-a", "both: the look wins")
        d.set("custom-gone", forKey: "startingLookID")
        XCTAssertEqual(StartingScene.load(from: d), ShotBuiltIns.everyoneID, "its look was deleted: the legacy shot")
        d.removeObject(forKey: "startingShot")
        d.set("custom-a", forKey: "startingLookID")
        XCTAssertEqual(StartingScene.load(from: d), "custom-a", "look id only")
    }

    func testTheNewKeyWinsOverTheOldOnesAndLoadNeverWrites() {
        let d = suite()
        d.set("everyone", forKey: "startingShot")
        d.set("activeSpeaker", forKey: "startingSceneID")
        XCTAssertEqual(StartingScene.load(from: d), ShotBuiltIns.activeSpeakerID)
        let e = suite()
        e.set("everyone", forKey: "startingShot")
        _ = StartingScene.load(from: e)
        XCTAssertNil(e.object(forKey: "startingSceneID"), "reading migrates in memory; it saves when the owner changes it")
    }

    // MARK: the settings file

    func testTheIdTravelsAndTheOldKeyIsOnlyRead() {
        var t = SettingsTransfer()
        SavedSettings.startingSceneID.file.wire?.put("custom-a", &t)
        XCTAssertEqual(t.startingSceneID, "custom-a")
        var out = SettingsTransfer()
        SavedSettings.startingShot.file.wire?.put(.everyone, &out)   // never called by a bound export; the kind says why
        if case .importOnly = SavedSettings.startingShot.file.kind {} else { XCTFail("the legacy shot is import-only") }
        if case .travels = SavedSettings.startingSceneID.file.kind {} else { XCTFail("the id travels") }
    }

    func testImportOfAnOldFileDerivesTheIdFromItsStartingShot() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/settings/settings-file-old.json")
        let file = try JSONDecoder().decode(SettingsTransfer.self, from: Data(contentsOf: url))
        XCTAssertNil(file.startingSceneID)
        XCTAssertEqual(StartingScene.imported(sceneID: file.startingSceneID, legacyShot: file.startingShot), ShotBuiltIns.everyoneID)
    }

    func testImportPrefersTheNewIdAndSaysNothingWhenThereIsNone() {
        XCTAssertEqual(StartingScene.imported(sceneID: "custom-a", legacyShot: "everyone"), "custom-a")
        XCTAssertNil(StartingScene.imported(sceneID: nil, legacyShot: nil), "this Mac keeps its own")
        XCTAssertNil(StartingScene.imported(sceneID: "", legacyShot: "nonsense"))
    }

    func testAnImportedIdThisMacLacksFallsBackToMe() {
        XCTAssertEqual(StartingScene.resolve("custom-from-elsewhere", library: ShotLibrary()), ShotBuiltIns.myStageID)
    }

    // MARK: Home's pop-out names and honours a custom scene

    func testHomeNamesACustomStartingSceneAndSelectsItsTile() {
        let lib = ShotLibrary(saved: [custom("custom-a", "Talk")])
        let current = StartingScene.resolve("custom-a", library: lib)
        let name = StartingScene.name(current, library: lib)
        XCTAssertEqual(name, "Talk")
        XCTAssertEqual(RecordLiteRules.summary(autoRecord: false, scene: name), "Recording starts when you press Record, on Talk.")
        XCTAssertEqual(RecordLiteRules.headerValue(scene: name), "Talk")
        XCTAssertEqual(PreviewModeRules.summary(.recording, .init(camera: .live, sharing: false, screenReady: true), startingSceneName: name), "The recording starts on Talk.")
        XCTAssertEqual(StartingScene.choices(library: lib).filter { $0.design.id == current }.count, 1, "its own tile is selected")
    }

    // Spec: studio-recording R134
    func testHomeOffersEverySceneInTheLibrarysOrder() {
        let me = ShotBuiltIns.myStageID
        XCTAssertEqual(StartingScene.choices(library: ShotLibrary()).filter { $0.symbol == nil }.map(\.design.id), [ShotBuiltIns.discussionID],
                       "an untouched built-in keeps its symbol; Discussion is drawn (R146)")
        var edited = ShotBuiltIns.design(me)!
        edited.boxes[0].rect = UnitRect(x: 0, y: 0, w: 0.5, h: 0.5)
        let lib = ShotLibrary(saved: [custom("custom-a", "Talk"), edited], order: ["custom-a", me])
        let choices = StartingScene.choices(library: lib)
        XCTAssertEqual(choices.map(\.design.id), lib.all.map(\.id))
        XCTAssertEqual(choices.first?.design.name, "Talk")
        XCTAssertNil(choices[0].symbol, "a scene you made is drawn")
        XCTAssertNil(choices[1].symbol, "so is a built-in you changed")
    }

    func testHomesQuickPickWritesTheOneIdAndTheDirectorFollowsIt() {
        let lib = ShotLibrary(saved: [custom("custom-a", "Talk")])
        var d = ProgramDirector()
        _ = d.set { $0.library = lib }
        _ = d.set { $0.startingSceneID = "custom-a" }
        XCTAssertEqual(d.handle(.programStarted)?.shot, .design(lib.design("custom-a")!), "a custom Starts here is honoured")
        // Home picks Everyone: the same one value, so the next start is Everyone (and Home's pick is no longer ignored).
        XCTAssertEqual(d.set { $0.startingSceneID = ShotBuiltIns.everyoneID }?.shot, .everyone)
    }
}
