import XCTest

// Spec: studio-recording R34, Camera 2 (the second local camera, recording only).
final class Camera2RulesTests: XCTestCase {
    private let cams = ["built-in", "usb", "phone", "wifi"]

    // MARK: R34.1 The picker's list

    // Spec: studio-recording R34.1
    func testTheListLeavesOutTheMainCamera() {
        XCTAssertEqual(Camera2Rules.choiceIDs(available: cams, main: "built-in", switchList: [], switchEnabled: false),
                       ["usb", "phone", "wifi"])
    }

    // Spec: studio-recording R34.1
    func testTheListLeavesOutSwitchCamerasOnlyWhileSwitchingIsOn() {
        XCTAssertEqual(Camera2Rules.choiceIDs(available: cams, main: "built-in", switchList: ["built-in", "usb"], switchEnabled: true),
                       ["phone", "wifi"])
        XCTAssertEqual(Camera2Rules.choiceIDs(available: cams, main: "built-in", switchList: ["built-in", "usb"], switchEnabled: false),
                       ["usb", "phone", "wifi"], "a stale list with switching off takes nothing")
    }

    // Spec: studio-recording R34.1
    func testNoMainCameraAndNoCamerasAreHandled() {
        XCTAssertEqual(Camera2Rules.choiceIDs(available: cams, main: nil, switchList: [], switchEnabled: false), cams)
        XCTAssertEqual(Camera2Rules.choiceIDs(available: [], main: "x", switchList: [], switchEnabled: true), [])
        XCTAssertEqual(Camera2Rules.choiceIDs(available: ["a", "a"], main: nil, switchList: [], switchEnabled: false), ["a"])
    }

    // Spec: studio-recording R34.1
    func testASavedChoiceThatStillWorksCounts() {
        XCTAssertEqual(Camera2Rules.effectiveUID(saved: "phone", available: cams, main: "built-in", switchList: [], switchEnabled: false), "phone")
    }

    // Spec: studio-recording R34.1
    func testASavedChoiceBecomesNoneWhenEmptyMissingOrTaken() {
        func eff(_ saved: String, main: String? = "built-in", list: [String] = [], on: Bool = false, available: [String]? = nil) -> String? {
            Camera2Rules.effectiveUID(saved: saved, available: available ?? cams, main: main, switchList: list, switchEnabled: on)
        }
        XCTAssertNil(eff(""), "nothing saved")
        XCTAssertNil(eff("phone", available: ["built-in", "usb"]), "unplugged")
        XCTAssertNil(eff("phone", main: "phone"), "it became the main camera")
        XCTAssertNil(eff("phone", list: ["built-in", "phone"], on: true), "it joined the camera-switch list")
        XCTAssertEqual(eff("phone", list: ["built-in", "phone"], on: false), "phone")
    }

    // Spec: studio-recording R34.1
    func testTheSettingsCaptionSaysItIsRecordingOnly() {
        XCTAssertTrue(StudioSettingsRules.camera2Caption(chosen: true).contains("in the recording"))
        XCTAssertFalse(StudioSettingsRules.camera2Caption(chosen: true).lowercased().contains("class"))
        XCTAssertFalse(StudioSettingsRules.camera2Caption(chosen: false).lowercased().contains("class"))
    }

    // MARK: R34.5 Shots

    private func sources(camera2: Bool, me: Bool = true) -> DirectorSources {
        DirectorSources(ownerCameraOn: me, camera2On: camera2)
    }

    // Spec: studio-recording R34.5
    func testTheCamera2RoleIsPresentOnlyWithAFreshFrame() {
        XCTAssertEqual(ShotDesignRules.sources(for: .camera2, sources(camera2: true)), [.camera2])
        XCTAssertEqual(ShotDesignRules.sources(for: .camera2, sources(camera2: false)), [])
        XCTAssertEqual(ShotRole.camera2.title, "Second camera")
        XCTAssertFalse(ShotRole.camera2.isOverlay)
    }

    // Spec: studio-recording R34.5
    func testMeAndCamera2SitSideBySideAndDropTheEmptyBox() throws {
        let d = try XCTUnwrap(ShotBuiltIns.design(ShotBuiltIns.meAndCamera2ID))
        XCTAssertEqual(d.name, "Two cameras")
        let both = ShotDesignRules.resolve(d, sources(camera2: true))
        XCTAssertEqual(both.boxes.map(\.rect), [CGRect(x: 0, y: 0, width: 960, height: 1080), CGRect(x: 960, y: 0, width: 960, height: 1080)])
        XCTAssertEqual(both.boxes.map(\.sources), [[.ownerCamera], [.camera2]])
        let mine = ShotDesignRules.resolve(d, sources(camera2: false))
        XCTAssertEqual(mine.boxes.map(\.sources), [[.ownerCamera]], "no Camera 2 frame: its half is left out")
    }

    // Spec: studio-recording R34.5
    func testCamera2AloneFillsTheFrameAndFallsBackToMyStageWhenItHasNoPicture() throws {
        let d = try XCTUnwrap(ShotBuiltIns.design(ShotBuiltIns.camera2ID))
        let on = ShotDesignRules.resolve(d, sources(camera2: true))
        XCTAssertEqual(on.boxes.map(\.sources), [[.camera2]])
        XCTAssertEqual(on.boxes[0].rect, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let off = ShotDesignRules.resolve(d, sources(camera2: false))
        XCTAssertTrue(off.fellBackToStage)
        XCTAssertEqual(off.boxes.map(\.sources), [[.stage]])
    }

    // Spec: studio-recording R34.5
    func testTheBuiltInsAreLockedAndNeverGetATileOfTheirOwnUnlessOffered() {
        XCTAssertTrue(ShotBuiltIns.camera2IDs.allSatisfy { ShotBuiltIns.design($0)?.locked == true })
        XCTAssertTrue(ShotLibrary().panelDesigns.isEmpty)
        var lib = ShotLibrary()
        var e = ShotBuiltIns.design(ShotBuiltIns.camera2ID)!; e.name = "Phone"
        lib.save(e)
        XCTAssertTrue(lib.panelDesigns.isEmpty, "an edited Camera 2 shot still waits for a Camera 2")
        XCTAssertEqual(Camera2Rules.offeredBuiltIns(library: lib, chosen: true).map(\.name), ["Two cameras", "Phone"])
        XCTAssertTrue(Camera2Rules.offeredBuiltIns(library: lib, chosen: false).isEmpty)
    }

    private func tiles(camera2: Bool, others: [PanelPerson] = [PanelPerson(id: 10, name: "Ana")]) -> [ShotTile] {
        ShotTileRules.tiles(others: others, owner: PanelPerson(id: SpeakerDwell.owner, name: "Me"), share: nil, recentSpeakers: [],
                            live: .myStage, corner: .bottomRight, widthFraction: 0.25, camera2: camera2)
    }

    // Spec: studio-recording R34.5
    func testTheStudioPanelOffersTheShotsOnlyWithACamera2() {
        XCTAssertFalse(tiles(camera2: false).contains { $0.shot.usesCamera2 })
        let t = tiles(camera2: true)
        XCTAssertEqual(t.filter { $0.shot.usesCamera2 }.map(\.label), ["Two cameras", "Second camera"])
    }

    // Spec: studio-recording R34.5
    func testTheNewShotsNumberAfterThePinnedKeys() {
        let t = tiles(camera2: true)
        XCTAssertEqual(t.prefix(3).map(\.key), [1, 2, 3], "Active speaker, Everyone and My stage keep 1 to 3")
        XCTAssertEqual(t.prefix(3).map(\.label), ["Active speaker", "Everyone", "My stage"])
        // R41.4: the keys follow the strip: Two cameras is the sixth scene, Second camera the seventh.
        XCTAssertEqual(t[3].label, "Two cameras"); XCTAssertEqual(t[3].key, 6)
        XCTAssertEqual(t[4].label, "Second camera"); XCTAssertEqual(t[4].key, 7)
        XCTAssertEqual(tiles(camera2: false).prefix(3).map(\.key), [1, 2, 3])
    }

    // Spec: studio-recording R34.5
    func testAloneInTheMeetingTheShotsAreStillOffered() {
        let t = tiles(camera2: true, others: [])
        XCTAssertEqual(t.map(\.label), ["My stage", "Two cameras", "Second camera"])
        XCTAssertEqual(t.map(\.key), [3, 6, 7])
    }

    // Spec: studio-recording R34.5
    func testAShotWithACamera2BoxIsOfferedOnlyWithACamera2() {
        let d = Shot.design(ShotBuiltIns.design(ShotBuiltIns.camera2ID)!)
        XCTAssertTrue(d.usesCamera2)
        XCTAssertFalse(Shot.myStage.usesCamera2)
        XCTAssertFalse(Shot.design(ShotBuiltIns.design("myStage")!).usesCamera2)
        XCTAssertFalse(Camera2Rules.isOffered(d, chosen: false))
        XCTAssertTrue(Camera2Rules.isOffered(d, chosen: true))
        XCTAssertTrue(Camera2Rules.isOffered(.myStage, chosen: false))
    }

    // MARK: R34.6 Open only when needed

    // Spec: studio-recording R34.6
    func testCamera2RunsOnlyWhenChosenAndUsed() {
        let cam2 = Shot.design(ShotBuiltIns.design(ShotBuiltIns.camera2ID)!)
        let plain = Shot.design(ShotBuiltIns.design("everyone")!)
        XCTAssertFalse(Camera2Rules.needsCamera2(chosen: false, live: cam2, previewed: [cam2]), "None: never opened")
        XCTAssertFalse(Camera2Rules.needsCamera2(chosen: true, live: .myStage, previewed: []), "the default shot, no panel: closed")
        XCTAssertFalse(Camera2Rules.needsCamera2(chosen: true, live: plain, previewed: [plain, .everyone]))
        XCTAssertTrue(Camera2Rules.needsCamera2(chosen: true, live: cam2, previewed: []), "the live shot uses it")
        XCTAssertTrue(Camera2Rules.needsCamera2(chosen: true, live: .myStage, previewed: [plain, cam2]), "a shown preview uses it")
    }

    // MARK: R39.1 Phone over wifi

    // Spec: studio-recording R39.1
    func testPhoneOverWifiIsAlwaysAKeptChoice() {
        let w = Camera2Rules.wifiPhoneUID
        XCTAssertEqual(Camera2Rules.effectiveUID(saved: w, available: [], main: nil, switchList: [], switchEnabled: false), w)
        XCTAssertEqual(Camera2Rules.effectiveUID(saved: w, available: cams, main: "built-in", switchList: cams, switchEnabled: true), w)
        XCTAssertTrue(Camera2Rules.isWifiPhone(w))
        XCTAssertFalse(Camera2Rules.isWifiPhone("usb"))
        XCTAssertFalse(Camera2Rules.isWifiPhone(nil))
        XCTAssertFalse(Camera2Rules.choiceIDs(available: cams, main: nil, switchList: [], switchEnabled: false).contains(w),
                       "it is not a capture device, the picker adds it itself")
    }

    // Spec: studio-recording R39.1
    func testPhoneCountsOnlyWhileConnectedAndKeepsTheChoice() {
        let w = Camera2Rules.wifiPhoneUID
        XCTAssertNil(Camera2Rules.effectiveUID(saved: w, available: cams, main: nil, switchList: [], switchEnabled: false, wifiConnected: false))
        XCTAssertEqual(Camera2Rules.effectiveUID(saved: w, available: cams, main: nil, switchList: [], switchEnabled: false, wifiConnected: true), w)
    }
}
