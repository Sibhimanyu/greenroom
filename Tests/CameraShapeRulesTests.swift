import XCTest

// Spec: studio-recording R60, your camera's shape in the recording; R60.8, Me and Share + camera.
final class CameraShapeRulesTests: XCTestCase {
    private let full = UnitRect(x: 0, y: 0, w: 1, h: 1)
    private let corner = ShotStandard.cornerCamera

    // Spec: studio-recording R60.1
    func testRoundedIsTheDefaultAndSavedAsAString() {
        XCTAssertEqual(SavedSettings.recordingCameraShape.defaultValue, .rounded)
        let d = UserDefaults(suiteName: "CameraShapeRulesTests")!
        d.removePersistentDomain(forName: "CameraShapeRulesTests")
        XCTAssertEqual(SavedSettings.recordingCameraShape.load(from: d), .rounded)
        SavedSettings.recordingCameraShape.save(.cutout, to: d)
        XCTAssertEqual(SavedSettings.recordingCameraShape.load(from: d), .cutout)
        d.set("nonsense", forKey: "recordingCameraShape")
        XCTAssertEqual(SavedSettings.recordingCameraShape.load(from: d), .rounded)
    }

    // Spec: studio-recording R60.1
    func testTheChoiceTravelsInSettingsFiles() {
        XCTAssertTrue(SettingsCatalog.entries.contains { $0.key == "recordingCameraShape" })
    }

    // Spec: studio-recording R60.4
    func testAFullFrameBoxIsNeverOverSomething() {
        XCTAssertFalse(CameraShapeRules.isOver(full, behind: [full]))
    }

    // Spec: studio-recording R60.4
    func testACornerBoxOverAScreenIsOver() {
        XCTAssertTrue(CameraShapeRules.isOver(corner, behind: [full]))
    }

    // Spec: studio-recording R60.4
    func testASmallBoxAloneOrBesideAnotherIsNotOver() {
        XCTAssertFalse(CameraShapeRules.isOver(corner, behind: []))
        XCTAssertFalse(CameraShapeRules.isOver(UnitRect(x: 0.5, y: 0, w: 0.5, h: 1), behind: [UnitRect(x: 0, y: 0, w: 0.5, h: 1)]))
    }

    // Spec: studio-recording R60.2, R60.8
    func testOnlyMyCameraOverSomethingIsShaped() {
        XCTAssertEqual(CameraShapeRules.effective(chosen: .circle, over: true, masksReady: false), .circle)
        XCTAssertEqual(CameraShapeRules.effective(chosen: .circle, over: false, masksReady: true), .rounded)
        XCTAssertEqual(CameraShapeRules.effective(chosen: .cutout, over: true, isMine: false, masksReady: true), .rounded)
        XCTAssertEqual(ShareCameraScene.cornerShape(chosen: .cutout, cameraIsMine: false), .rounded)
        XCTAssertEqual(ShareCameraScene.cornerShape(chosen: .cutout, cameraIsMine: true), .cutout)
    }

    // Spec: studio-recording R60.2
    func testACutoutWithoutAMaskFallsBackToRoundedForThatFrame() {
        XCTAssertEqual(CameraShapeRules.effective(chosen: .cutout, over: true, masksReady: false), .rounded)
        XCTAssertEqual(CameraShapeRules.effective(chosen: .cutout, over: true, masksReady: true), .cutout)
    }

    // Spec: studio-recording R60.2
    func testTheLastGoodMaskIsHeldForHalfASecond() {
        var held = HeldValue<Int>()
        XCTAssertEqual(held.resolve(7, now: 10), 7)
        XCTAssertEqual(held.resolve(nil, now: 10.4), 7)
        XCTAssertNil(held.resolve(nil, now: 10.6))
        XCTAssertNil(held.resolve(nil, now: 10.7), "once gone it stays gone until a new mask arrives")
        XCTAssertEqual(held.resolve(9, now: 11), 9)
    }

    // Spec: studio-recording R60.2
    func testACircleIsASquareOfTheBoxsShorterSideCentred() {
        let box = CGRect(x: 100, y: 50, width: 480, height: 270)
        let r = CameraShapeRules.circleRects(in: box, count: 1)
        XCTAssertEqual(r, [CGRect(x: 205, y: 50, width: 270, height: 270)])
    }

    // Spec: studio-recording R60.3
    func testTwoCirclesSitSideBySideInsideTheBox() {
        let box = CGRect(x: 0, y: 0, width: 480, height: 270)
        let r = CameraShapeRules.circleRects(in: box, count: 2)
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0].width, r[1].width, accuracy: 0.001)
        XCTAssertLessThanOrEqual(r[1].maxX, box.maxX + 0.001)
        XCTAssertGreaterThanOrEqual(r[0].minX, box.minX - 0.001)
        XCTAssertLessThan(r[0].maxX, r[1].minX)
        XCTAssertEqual(r[0].midY, box.midY, accuracy: 0.001)
    }

    // Spec: studio-recording R60.3
    func testTwoCutoutsTakeHalvesOfTheBox() {
        let box = CGRect(x: 0, y: 0, width: 480, height: 270)
        XCTAssertEqual(CameraShapeRules.cutoutRects(in: box, count: 1), [box])
        XCTAssertEqual(CameraShapeRules.cutoutRects(in: box, count: 2),
                       [CGRect(x: 0, y: 0, width: 240, height: 270), CGRect(x: 240, y: 0, width: 240, height: 270)])
        XCTAssertEqual(CameraShapeRules.cutoutRects(in: box, count: 0), [])
    }

    // Spec: studio-recording R60.2
    func testACutoutIsEnlargedFromItsBottomCentre() {
        let slot = CGRect(x: 100, y: 40, width: 400, height: 200)
        let z = CameraShapeRules.zoomedSlot(slot)
        XCTAssertEqual(z.minY, slot.minY)
        XCTAssertEqual(z.midX, slot.midX, accuracy: 0.001)
        XCTAssertEqual(z.width, 400 * CameraShapeRules.cutoutZoom, accuracy: 0.001)
        XCTAssertEqual(z.height, 200 * CameraShapeRules.cutoutZoom, accuracy: 0.001)
    }

    // Spec: studio-recording R60.2
    func testACutoutNearTheBottomStandsOnTheEdge() {
        let canvas = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let corner = CGRect(x: 1392, y: 38, width: 480, height: 270)
        XCTAssertEqual(CameraShapeRules.cutoutBox(corner, in: canvas), CGRect(x: 1392, y: 0, width: 480, height: 270))
        let high = CGRect(x: 100, y: 400, width: 480, height: 270)
        XCTAssertEqual(CameraShapeRules.cutoutBox(high, in: canvas), high)
    }

    // Spec: studio-recording R60.6
    func testSegmentationForTheCutoutAloneIsNamed() {
        XCTAssertTrue(CameraShapeRules.wantsPersonMask(.cutout))
        XCTAssertFalse(CameraShapeRules.wantsPersonMask(.circle))
        XCTAssertFalse(CameraShapeRules.wantsPersonMask(.rounded))
        XCTAssertTrue(CameraShapeRules.startsSegmentationForCutoutOnly(shape: .cutout, backgroundOn: false))
        XCTAssertFalse(CameraShapeRules.startsSegmentationForCutoutOnly(shape: .cutout, backgroundOn: true))
    }

    // Spec: studio-recording R60.6
    func testTheCostIsAveragedOver120Frames() {
        var meter = SegmentationCostMeter()
        for _ in 0..<119 { XCTAssertNil(meter.add(0.010)) }
        XCTAssertEqual(try XCTUnwrap(meter.add(0.010)), 10, accuracy: 0.001)
        XCTAssertNil(meter.add(0.010), "a new window starts")
    }

    // Spec: studio-recording R60.5
    func testTheWords() {
        XCTAssertEqual(CameraShapeRules.rowTitle, "Your camera in the recording")
        XCTAssertEqual(CameraShapeRules.rowCaption, "Used where your camera sits over your screen. Zoom always gets the plain picture.")
        XCTAssertEqual(RecordingCameraShape.allCases.map(\.title), ["Rounded", "Circle", "Cutout"])
    }

    // Spec: studio-recording R60.8
    func testMeIsTheCameraPictureAlwaysAndNeverTheScreen() {
        XCTAssertEqual(MeScene.decide(camera: true), .cameraFull)
        XCTAssertEqual(MeScene.decide(camera: false), .card)
    }

    // Spec: studio-recording R60.8
    func testShareCameraFollowsSharingAndFallsBackToMe() {
        XCTAssertEqual(ShareCameraScene.decide(sharing: true, camera: true), .screenWithCorner)
        XCTAssertEqual(ShareCameraScene.decide(sharing: true, camera: false), .screenOnly)
        XCTAssertEqual(ShareCameraScene.decide(sharing: false, camera: true), .me)
        XCTAssertEqual(ShareCameraScene.decide(sharing: false, camera: false), .me)
    }

    // Spec: studio-recording R60.8
    func testShareCameraLayoutIsMeWhenNobodyShares() {
        let s = DirectorSources(people: [], ownerCameraOn: true)
        let cells = DirectorRules.layout(for: .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25), sources: s)
        XCTAssertEqual(cells.map(\.source), [.stage])
        let mine = DirectorSources(people: [], ownerCameraOn: true, ownerScreenOn: true)
        XCTAssertEqual(DirectorRules.layout(for: .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25), sources: mine).map(\.source),
                       [.ownerScreen, .ownerCamera])
        let noCamera = DirectorSources(people: [], ownerCameraOn: false, ownerScreenOn: true)
        XCTAssertEqual(DirectorRules.layout(for: .shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25), sources: noCamera).map(\.source),
                       [.ownerScreen])
    }

    // Spec: studio-recording R60.8
    func testTheBuiltInShareCameraSceneIsMeWhenNobodyShares() {
        let design = ShotBuiltIns.design(ShotBuiltIns.shareCameraID)!
        let nobody = ShotDesignRules.resolve(design, DirectorSources(people: [], ownerCameraOn: true))
        XCTAssertTrue(nobody.fellBackToStage)
        let mine = ShotDesignRules.resolve(design, DirectorSources(people: [], ownerCameraOn: true, ownerScreenOn: true, sharer: SpeakerDwell.owner))
        XCTAssertEqual(mine.boxes.map(\.sources), [[.ownerScreen], [.ownerCamera]])
    }

    func testTheCutoutCostIsSaidNoSoonerThanAsked() {
        var meter = SegmentationCostMeter()
        XCTAssertTrue(meter.due(now: 10, every: 300))
        XCTAssertFalse(meter.due(now: 14, every: 300))
        XCTAssertTrue(meter.due(now: 310, every: 300))
        meter.reset()
        XCTAssertTrue(meter.due(now: 311, every: 300), "started again: the first average is said")
        XCTAssertTrue(meter.due(now: 311, every: 0))
    }

    func testInARoomOnlyARecordingAsksForTheShapesMask() {
        XCTAssertFalse(CameraShapeRules.wantsPersonMask(.cutout, roomOpen: true, take: false), "no recording: not looked for")
        XCTAssertTrue(CameraShapeRules.wantsPersonMask(.cutout, roomOpen: true, take: true), "starts for a take")
        XCTAssertFalse(CameraShapeRules.wantsPersonMask(.rounded, roomOpen: true, take: true))
        XCTAssertTrue(CameraShapeRules.wantsPersonMask(.cutout, roomOpen: false, take: false), "outside a room, as before")
    }
}
