import XCTest

// Spec: studio-recording R41, Settings > Studio works like Workspaces (the order, the keys, the switch).
final class StudioScenesTests: XCTestCase {
    private func custom(_ id: String, _ name: String = "X") -> ShotDesign {
        ShotDesign(id: id, name: name, boxes: [ShotBox(role: .camera1, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))])
    }
    private let me = PanelPerson(id: SpeakerDwell.owner, name: "Me")
    private let ana = PanelPerson(id: 10, name: "Ana")

    // MARK: Order (R41.3)

    // Spec: studio-recording R41.3
    func testNoSavedOrderIsTheCurrentOrderSoNobodyMigrates() {
        let lib = ShotLibrary(saved: [custom("custom-a"), custom("custom-b")])
        XCTAssertEqual(lib.all.map(\.id), ShotBuiltIns.all.map(\.id) + ["custom-a", "custom-b"])
        XCTAssertTrue(lib.order.isEmpty)
    }

    // Spec: studio-recording R41.3
    func testMovingLeftAndRightSwapsAndIsSaved() {
        var lib = ShotLibrary(saved: [custom("custom-a")])
        XCTAssertTrue(lib.move("custom-a", by: -1))
        XCTAssertEqual(lib.all.map(\.id).suffix(2), ["custom-a", ShotBuiltIns.camera2ID])
        XCTAssertTrue(lib.move(ShotBuiltIns.activeSpeakerID, by: 1))
        XCTAssertEqual(lib.all.first?.id, ShotBuiltIns.everyoneID)
        XCTAssertFalse(lib.move(ShotBuiltIns.everyoneID, by: -1), "already first")
        XCTAssertFalse(lib.move("nope", by: 1))
        let reloaded = ShotLibrary(saved: lib.saved, order: lib.order)
        XCTAssertEqual(reloaded.all.map(\.id), lib.all.map(\.id), "the order survives a reload")
    }

    // Spec: studio-recording R41.3
    func testNewScenesJoinTheEndAndDeletedOnesLeaveTheOrder() {
        var lib = ShotLibrary(saved: [custom("custom-a")])
        lib.move("custom-a", by: -1)
        lib.save(custom("custom-b"))
        XCTAssertEqual(lib.all.last?.id, "custom-b")
        XCTAssertTrue(lib.delete("custom-a"))
        XCTAssertFalse(lib.all.contains { $0.id == "custom-a" })
        XCTAssertFalse(lib.order.contains("custom-a"))
    }

    // MARK: Keys (R41.4)

    // Spec: studio-recording R41.4
    func testKeysAreThePlaceInTheStripAndNoneAfterTheNinth() {
        var lib = ShotLibrary()
        XCTAssertEqual(SceneKeyRules.key(of: ShotBuiltIns.myStageID, in: lib), 3)
        XCTAssertEqual(SceneKeyRules.used(in: lib), 7)
        for i in 0..<4 { lib.save(custom("custom-\(i)")) }
        XCTAssertEqual(SceneKeyRules.key(of: "custom-1", in: lib), 9)
        XCTAssertNil(SceneKeyRules.key(of: "custom-2", in: lib), "past the ninth: click only")
        XCTAssertEqual(SceneKeyRules.used(in: lib), 9)
        XCTAssertNil(SceneKeyRules.key(of: "missing", in: lib))
    }

    private func tiles(_ lib: ShotLibrary, others: [PanelPerson] = [PanelPerson(id: 10, name: "Ana")], camera2: Bool = false,
                       sharer: UInt32? = nil) -> [ShotTile] {
        ShotTileRules.tiles(others: others, owner: me, share: sharer.map { .init(sharerID: $0) }, recentSpeakers: [], live: .myStage,
                            corner: .bottomRight, widthFraction: 0.25, library: lib, camera2: camera2)
    }

    // Spec: studio-recording R41.4
    func testMovingASceneMovesItsKey() {
        var lib = ShotLibrary()
        lib.move(ShotBuiltIns.myStageID, by: -1); lib.move(ShotBuiltIns.myStageID, by: -1)   // My stage is now first
        let t = tiles(lib)
        XCTAssertEqual(ShotTileRules.tile(forKey: 1, in: t)?.label, "My stage")
        XCTAssertEqual(ShotTileRules.tile(forKey: 2, in: t)?.label, "Active speaker")
        XCTAssertEqual(ShotTileRules.tile(forKey: 3, in: t)?.label, "Everyone")
    }

    // Spec: studio-recording R41.4
    func testPeopleTilesGetOnlyTheKeysTheScenesLeave() {
        let t = tiles(ShotLibrary())
        XCTAssertEqual(t.first { $0.label == "Ana" }?.key, 8, "seven scenes use 1 to 7")
        var full = ShotLibrary()
        for i in 0..<2 { full.save(custom("custom-\(i)", "S\(i)")) }
        XCTAssertNil(tiles(full).first { $0.label == "Ana" }?.key, "nine scenes use every key: people are click only")
        XCTAssertNotNil(tiles(full).first { $0.label == "Ana" })
    }

    // Spec: studio-recording R41.4
    func testASceneHiddenAsADuplicateKeepsItsNumberAndItsKeyPicksTheTwin() {
        // Alone and not sharing, a scene that is just My stage full frame draws exactly My stage, so R32.2 hides it.
        let lib = ShotLibrary(saved: [ShotDesign(id: "custom-a", name: "Mine", boxes: [ShotBox(role: .myScreen, rect: UnitRect(x: 0, y: 0, w: 1, h: 1))])])
        let t = tiles(lib, others: [])
        XCTAssertFalse(t.contains { $0.label == "Mine" })
        let key = SceneKeyRules.key(of: "custom-a", in: lib)!
        XCTAssertEqual(key, 8)
        XCTAssertEqual(ShotTileRules.tile(forKey: key, in: t)?.label, "My stage")
        XCTAssertEqual(ShotTileRules.tile(forKey: 3, in: t)?.label, "My stage")
        XCTAssertEqual(t.first?.key, 3, "the visible tile shows its own number")
    }

    // Spec: studio-recording R41.4
    func testASceneWithNoTileRightNowPicksNothingAndNumbersStayPut() {
        let withoutCamera2 = tiles(ShotLibrary())
        XCTAssertNil(ShotTileRules.tile(forKey: 6, in: withoutCamera2), "Two cameras is not offered with no second camera")
        let with = tiles(ShotLibrary(), camera2: true)
        XCTAssertEqual(ShotTileRules.tile(forKey: 6, in: with)?.label, "Two cameras", "plugging a camera in does not renumber")
        XCTAssertEqual(ShotTileRules.tile(forKey: 3, in: with)?.label, "My stage")
    }

    // MARK: The switch (R41.2)

    // Spec: studio-recording R41.2
    func testOffIsAlwaysMyStage() {
        XCTAssertEqual(StudioSwitchRules.effective(.everyone, studioOn: false), .myStage)
        XCTAssertEqual(StudioSwitchRules.effective(.everyone, studioOn: true), .everyone)
        XCTAssertEqual(StudioSwitchRules.dockValue(on: false), "Scenes off")
        XCTAssertEqual(StudioSwitchRules.dockValue(on: true), "Scenes")
    }

    // Spec: studio-recording R41.5
    func testTheSceneOnAirFollowsItsSavedVersionOrCutsToMyStage() {
        let a = custom("custom-a")
        var edited = a; edited.name = "Edited"
        XCTAssertEqual(StudioSwitchRules.shotAfterReplacing(live: .design(a), in: ShotLibrary(saved: [edited])), .design(edited))
        XCTAssertEqual(StudioSwitchRules.shotAfterReplacing(live: .design(a), in: ShotLibrary()), .myStage)
        XCTAssertEqual(StudioSwitchRules.shotAfterReplacing(live: .everyone, in: ShotLibrary()), .everyone)
    }

    // MARK: Trivial states (R41.7)

    // Spec: studio-recording R41.7
    func testDeletingTheSelectedSceneFallsBackToTheStartingShot() {
        var lib = ShotLibrary(saved: [custom("custom-a")])
        XCTAssertEqual(StudioSwitchRules.selectedID(savedID: "custom-a", startingShot: .everyone, library: lib), "custom-a")
        lib.delete("custom-a")
        XCTAssertEqual(StudioSwitchRules.selectedID(savedID: "custom-a", startingShot: .everyone, library: lib), ShotBuiltIns.everyoneID)
        XCTAssertEqual(StudioSwitchRules.requestedID("gone", library: lib), ShotBuiltIns.myStageID)
    }

    // Spec: studio-recording R41.1, R41.7
    func testTheResetMessageStatesTheCost() {
        XCTAssertTrue(StudioSwitchRules.resetMessage(customCount: 2, editedCount: 1).contains("removes your 2 scenes and undoes your edits to 1 built-in scene"))
        XCTAssertTrue(StudioSwitchRules.resetMessage(customCount: 0, editedCount: 0).contains("already the built-in ones"))
        XCTAssertTrue(StudioSwitchRules.resetMessage(customCount: 1, editedCount: 0).contains("recordings start on My stage"))
    }

    // Spec: studio-recording R41.3
    func testCardsCarryTheirKeyAndMoveRowsKnowTheEnds() {
        let lib = ShotLibrary()
        let cards = LookGalleryRules.cards(library: lib, startsHere: ShotBuiltIns.myStageID, meetingSees: nil, secondCameraInUse: false, othersInMeeting: nil)
        XCTAssertEqual(cards.map(\.key), [1, 2, 3, 4, 5, 6, 7])
        let first = LookGalleryRules.menu(for: lib.all[0], library: lib, startsHere: "", meetingSees: nil)
        XCTAssertFalse(first.first { $0.action == .moveLeft }!.enabled)
        XCTAssertTrue(first.first { $0.action == .moveRight }!.enabled)
        let last = LookGalleryRules.menu(for: lib.all[6], library: lib, startsHere: "", meetingSees: nil)
        XCTAssertFalse(last.first { $0.action == .moveRight }!.enabled)
    }
}

// Spec: studio-recording R43.1, the facing switch says in plain words which cameras it switches between.
final class SwitchingLineTests: XCTestCase {
    func testNamesTheCamerasOnlyWithTwoOrMore() {
        XCTAssertNil(CameraCardRules.switchingLine(names: []))
        XCTAssertNil(CameraCardRules.switchingLine(names: ["A"]))
        XCTAssertEqual(CameraCardRules.switchingLine(names: ["A", "B"]), "Switches between A and B.")
        XCTAssertEqual(CameraCardRules.switchingLine(names: ["A", "B", "C"]), "Switches between A, B and C.")
    }
}
