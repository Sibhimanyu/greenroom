import XCTest

// Spec: studio-recording R38, Settings > Studio as one calm page.
final class StudioPageRulesTests: XCTestCase {
    private let mac = CameraSource(id: "mac", name: "MacBook camera", kind: .builtIn)
    private let phone = CameraSource(id: "phone", name: "Sibhi\u{2019}s iPhone", kind: .continuity)
    private let desk = CameraSource(id: "desk", name: "Desk View", kind: .deskView)

    // MARK: Cameras

    // Spec: studio-recording R38.2
    func testTwoInUseGetBadgesAndTheRestOfferUse() {
        let cards = CameraCardRules.cards(sources: [mac, phone, desk], slots: CameraSlots(main: "mac", second: "phone"))
        XCTAssertEqual(cards.map(\.badge), ["Main", "In use", nil])
        XCTAssertEqual(cards.map(\.showsUseLink), [false, false, true])
        XCTAssertEqual(cards.map(\.name), ["MacBook camera", "Sibhi\u{2019}s iPhone", "Desk View"])
    }

    // Spec: studio-recording R38.2
    func testOneConnectedCameraSaysInUseNotMain() {
        let cards = CameraCardRules.cards(sources: [mac], slots: CameraSlots(main: "mac", second: nil))
        XCTAssertEqual(cards.map(\.badge), ["In use"])
        XCTAssertNil(CameraCardRules.footnote(connected: 1), "no 'pick up to two' line with one camera")
    }

    // Spec: studio-recording R38.2
    func testNoCameraIsOneLineAndNoCards() {
        XCTAssertEqual(CameraCardRules.footnote(connected: 0), "No camera connected.")
        XCTAssertFalse(CameraCardRules.showsCards(connected: 0))
        XCTAssertTrue(CameraCardRules.showsCards(connected: 1))
        XCTAssertEqual(CameraCardRules.footnote(connected: 2)?.hasPrefix("Pick up to two."), true)
    }

    // Spec: studio-recording R38.2
    func testUsingFillsTheMainThenTheSecondThenAsks() {
        XCTAssertEqual(CameraCardRules.use("phone", slots: CameraSlots(main: nil, second: nil)), .becomeMain)
        XCTAssertEqual(CameraCardRules.use("phone", slots: CameraSlots(main: "mac", second: nil)), .becomeSecond)
        XCTAssertEqual(CameraCardRules.use("desk", slots: CameraSlots(main: "mac", second: "phone")), .askReplace(main: "mac", second: "phone"))
        XCTAssertEqual(CameraCardRules.use("mac", slots: CameraSlots(main: "mac", second: "phone")), .nothing)
    }

    // Spec: studio-recording R38.2
    func testReplacingTheSecondKeepsTheMainAndReplacingTheMainMakesTheNewOneMain() {
        let slots = CameraSlots(main: "mac", second: "phone")
        XCTAssertEqual(CameraCardRules.replacing("phone", with: "desk", slots: slots), CameraSlots(main: "mac", second: "desk"))
        XCTAssertEqual(CameraCardRules.replacing("mac", with: "desk", slots: slots), CameraSlots(main: "desk", second: "phone"))
    }

    // Spec: studio-recording R38.2
    func testApplyingAPlanPlacesTheCamera() {
        XCTAssertEqual(CameraCardRules.applying(.becomeSecond, id: "phone", slots: CameraSlots(main: "mac", second: nil)),
                       CameraSlots(main: "mac", second: "phone"))
        XCTAssertEqual(CameraCardRules.applying(.askReplace(main: "a", second: "b"), id: "x", slots: CameraSlots(main: "a", second: "b")),
                       CameraSlots(main: "a", second: "b"), "asking changes nothing until answered")
    }

    // Spec: studio-recording R38.2
    func testMakeMainSwapsAndOnlyForTheSecond() {
        let slots = CameraSlots(main: "mac", second: "phone")
        XCTAssertTrue(CameraCardRules.canMakeMain("phone", slots: slots))
        XCTAssertFalse(CameraCardRules.canMakeMain("mac", slots: slots))
        XCTAssertFalse(CameraCardRules.canMakeMain("desk", slots: slots))
        XCTAssertEqual(CameraCardRules.makingMain("phone", slots: slots), CameraSlots(main: "phone", second: "mac"))
        XCTAssertEqual(CameraCardRules.makingMain("desk", slots: slots), slots)
    }

    // Spec: studio-recording R38.2
    func testStoppingUseKeepsOneCameraInUse() {
        let two = CameraSlots(main: "mac", second: "phone")
        XCTAssertEqual(CameraCardRules.stoppingUse(of: "phone", slots: two), CameraSlots(main: "mac", second: nil))
        XCTAssertEqual(CameraCardRules.stoppingUse(of: "mac", slots: two), CameraSlots(main: "phone", second: nil), "the second takes over as main")
        let one = CameraSlots(main: "mac", second: nil)
        XCTAssertFalse(CameraCardRules.canStopUsing("mac", slots: one))
        XCTAssertEqual(CameraCardRules.stoppingUse(of: "mac", slots: one), one)
    }

    // MARK: Looks

    private func custom(_ id: String, _ roles: [ShotRole]) -> ShotDesign {
        ShotDesign(id: id, name: id, boxes: roles.map { ShotBox(role: $0, rect: UnitRect(x: 0, y: 0, w: 0.5, h: 0.5)) })
    }

    // Spec: studio-recording R38.3
    func testStartsHereIsExactlyOneAndFallsBackWhenItsLookIsDeleted() {
        let lib = ShotLibrary(saved: [custom("custom-a", [.camera1])])
        XCTAssertEqual(LookGalleryRules.startsHereID(savedID: "custom-a", startingShot: .myStage, library: lib), "custom-a")
        XCTAssertEqual(LookGalleryRules.startsHereID(savedID: "custom-gone", startingShot: .myStage, library: lib), ShotBuiltIns.myStageID)
        XCTAssertEqual(LookGalleryRules.startsHereID(savedID: "", startingShot: .activeSpeaker, library: lib), ShotBuiltIns.activeSpeakerID)
        let cards = LookGalleryRules.cards(library: lib, startsHere: "custom-a", meetingSees: nil, secondCameraInUse: true, othersInMeeting: nil)
        XCTAssertEqual(cards.filter { $0.badges.contains(.startsHere) }.map(\.id), ["custom-a"])
    }

    // Spec: studio-recording R38.3
    func testMeetingSeesIsAtMostOneAndOnlyForCameraOnlyLooks() {
        let lib = ShotLibrary(saved: [custom("custom-a", [.camera1, .camera2]), custom("custom-b", [.camera1, .share])])
        XCTAssertEqual(LookGalleryRules.meetingSeesID(saved: "custom-a", library: lib), "custom-a")
        XCTAssertNil(LookGalleryRules.meetingSeesID(saved: "custom-b", library: lib), "a look with a screen cannot go to the meeting")
        XCTAssertNil(LookGalleryRules.meetingSeesID(saved: "custom-gone", library: lib))
        XCTAssertNil(LookGalleryRules.meetingSeesID(saved: "", library: lib), "none means the main camera alone")
    }

    // Spec: studio-recording R38.3
    func testALookThatNeedsASecondCameraSaysSoWhileOneIsNotInUse() {
        let two = custom("two", [.camera1, .camera2])
        XCTAssertEqual(LookGalleryRules.note(for: two, secondCameraInUse: false, othersInMeeting: nil), "Needs a second camera")
        XCTAssertNil(LookGalleryRules.note(for: two, secondCameraInUse: true, othersInMeeting: nil))
        XCTAssertNil(LookGalleryRules.note(for: custom("one", [.camera1]), secondCameraInUse: false, othersInMeeting: nil))
    }

    // Spec: studio-recording R38.3
    func testPeopleLooksSayNothingOutsideAMeetingAndNeedSomeoneInAnEmptyOne() {
        let speaker = custom("s", [.activeSpeaker])
        XCTAssertNil(LookGalleryRules.note(for: speaker, secondCameraInUse: true, othersInMeeting: nil), "no meeting: fine")
        XCTAssertEqual(LookGalleryRules.note(for: speaker, secondCameraInUse: true, othersInMeeting: 0), "Needs someone else in the meeting")
        XCTAssertNil(LookGalleryRules.note(for: speaker, secondCameraInUse: true, othersInMeeting: 2))
        XCTAssertEqual(LookGalleryRules.note(for: custom("x", [.camera2, .activeSpeaker]), secondCameraInUse: false, othersInMeeting: 0),
                       "Needs a second camera", "the second camera is named first")
    }

    // Spec: studio-recording R38.3
    func testBuiltInCamera2LooksStayInTheGalleryEvenWithoutASecondCamera() {
        let lib = ShotLibrary()
        let cards = LookGalleryRules.cards(library: lib, startsHere: ShotBuiltIns.myStageID, meetingSees: nil, secondCameraInUse: false, othersInMeeting: nil)
        XCTAssertEqual(cards.count, lib.all.count)
        XCTAssertEqual(cards.first { $0.id == ShotBuiltIns.meAndCamera2ID }?.note, "Needs a second camera")
    }

    // Spec: studio-recording R38.3
    func testTheMenuByKindOfLook() {
        let lib = ShotLibrary(saved: [custom("custom-a", [.camera1, .camera2]), custom("custom-b", [.camera1, .share])])
        let builtIn = LookGalleryRules.menu(for: ShotBuiltIns.design(ShotBuiltIns.myStageID)!, library: lib, startsHere: ShotBuiltIns.myStageID, meetingSees: nil)
        // Spec: studio-recording R41.3 (clicking the card starts recordings there; the menu has moves instead)
        XCTAssertEqual(builtIn.map(\.action), [.showToMeeting, .duplicate, .rename, .moveLeft, .moveRight])
        XCTAssertFalse(builtIn[0].enabled)
        XCTAssertEqual(builtIn[0].reason, "Only scenes made of cameras can go to the meeting.")
        XCTAssertFalse(builtIn[2].enabled, "built-ins keep their names")

        let cameras = LookGalleryRules.menu(for: lib.design("custom-a")!, library: lib, startsHere: ShotBuiltIns.myStageID, meetingSees: nil)
        XCTAssertEqual(cameras.map(\.action), [.showToMeeting, .duplicate, .rename, .delete, .moveLeft, .moveRight])
        XCTAssertTrue(cameras.allSatisfy(\.enabled))

        let shown = LookGalleryRules.menu(for: lib.design("custom-a")!, library: lib, startsHere: "custom-a", meetingSees: "custom-a")
        XCTAssertEqual(shown[0].title, "Stop showing this to the meeting")
        XCTAssertTrue(shown[0].enabled)
    }

    // Spec: studio-recording R38.3
    func testAnEditedBuiltInCanBeReset() {
        var edited = ShotBuiltIns.design(ShotBuiltIns.sideBySideID)!
        edited.name = "Side by side"
        edited.boxes[0].radius = 0.5
        let lib = ShotLibrary(saved: [edited])
        let items = LookGalleryRules.menu(for: lib.design(edited.id)!, library: lib, startsHere: ShotBuiltIns.myStageID, meetingSees: nil)
        XCTAssertTrue(items.map(\.action).contains(.reset))
        XCTAssertFalse(items.map(\.action).contains(.delete), "a built-in is never deleted")
        XCTAssertTrue(LookGalleryRules.cards(library: lib, startsHere: "x", meetingSees: nil, secondCameraInUse: true, othersInMeeting: nil)
            .first { $0.id == edited.id }!.isEdited)
    }

    // MARK: The starting look

    // Spec: studio-recording R38.3
    func testStartHereOnAnUneditedBuiltInKeepsTheLegacyStartingShot() {
        let lib = ShotLibrary()
        XCTAssertEqual(StartingLookRules.choice(for: ShotBuiltIns.activeSpeakerID, library: lib), .init(startingShot: .activeSpeaker, lookID: ""))
        XCTAssertEqual(StartingLookRules.choice(for: ShotBuiltIns.sideBySideID, library: lib), .init(startingShot: nil, lookID: ShotBuiltIns.sideBySideID))
        XCTAssertEqual(StartingLookRules.choice(for: "custom-a", library: ShotLibrary(saved: [custom("custom-a", [.camera1])])),
                       .init(startingShot: nil, lookID: "custom-a"))
    }

    // Spec: studio-recording R38.3
    func testTheProgramStartsOnTheStartingLook() {
        let a = custom("custom-a", [.camera1, .camera2])
        let lib = ShotLibrary(saved: [a])
        XCTAssertEqual(StartingLookRules.shot(savedID: "custom-a", startingShot: .myStage, library: lib, recordMode: false), .design(a))
        XCTAssertEqual(StartingLookRules.shot(savedID: "", startingShot: .everyone, library: lib, recordMode: false), .everyone)
        XCTAssertEqual(StartingLookRules.shot(savedID: "custom-gone", startingShot: .myStage, library: lib, recordMode: false), .myStage,
                       "a deleted starting look falls back")
    }

    // Spec: studio-recording R38.3
    func testRecordModeStartsOnMyStageWhenTheLookNeedsPeople() {
        let people = custom("custom-p", [.activeSpeaker])
        let lib = ShotLibrary(saved: [people, custom("custom-c", [.camera1])])
        XCTAssertEqual(StartingLookRules.shot(savedID: "custom-p", startingShot: .myStage, library: lib, recordMode: true), .myStage)
        XCTAssertEqual(StartingLookRules.shot(savedID: "", startingShot: .activeSpeaker, library: lib, recordMode: true), .myStage)
        if case .design(let d) = StartingLookRules.shot(savedID: "custom-c", startingShot: .myStage, library: lib, recordMode: true) {
            XCTAssertEqual(d.id, "custom-c")
        } else { XCTFail("a camera look can start a Record take") }
    }

    // MARK: Words

    // Spec: studio-recording R38.4
    func testChatSegmentsAndModerateFold() {
        XCTAssertEqual(StudioPageWords.chatChoices.map(StudioPageWords.chatSegment), ["Off", "Comments", "Window"])
        XCTAssertFalse(StudioPageWords.showsModerate(style: .off))
        XCTAssertTrue(StudioPageWords.showsModerate(style: .window))
        XCTAssertTrue(StudioPageWords.showsModerate(style: .liveComments))
    }

    // Spec: studio-recording R38.4
    func testReactionsFollowTheChatChoice() {
        var s = OverlaySettings()
        s.chatCorner = .topRight
        s.approveFirst = false
        let on = StudioPageWords.settingChat(.window, from: s)
        XCTAssertEqual(on.chatStyle, .window)
        XCTAssertTrue(on.reactionsOn)
        XCTAssertEqual(on.chatCorner, .topRight, "the corner is kept")
        XCTAssertFalse(on.approveFirst, "moderation is kept")
        let off = StudioPageWords.settingChat(.off, from: on)
        XCTAssertFalse(off.reactionsOn)
        XCTAssertEqual(StudioPageWords.settingChat(.liveComments, from: off).chatStyle, .liveComments)
    }

    // Spec: studio-recording R38.1
    func testNoUserVisibleCameraOneOrShotWordsOnThePage() {
        let words = [StudioPageWords.subtitle, StudioPageWords.camerasHeader, StudioPageWords.looksHeader, StudioPageWords.newLook,
                     StudioPageWords.chatDetail, StudioPageWords.startDetail, LookGalleryRules.hint, CameraCardRules.footnote(connected: 2) ?? "",
                     CameraCardRules.missingSecondNote, LookGalleryRules.notForMeetingReason]
        for w in words {
            XCTAssertFalse(w.contains("Camera 1") || w.contains("Camera 2"), w)
            XCTAssertFalse(w.lowercased().contains("shot"), w)
        }
    }

    // Spec: studio-recording R42.2 (a phone is a normal camera: it can be the main camera too)
    func testAPhoneCardUsesTheSlotsLikeAnyCamera() {
        let wifi = CameraSource(id: Camera2Rules.wifiPhoneUID, name: "Sibhi\u{2019}s iPhone (Wi-Fi)", kind: .phoneOverWiFi)
        let slots = CameraSlots(main: "mac", second: "desk")
        XCTAssertEqual(CameraCardRules.use(wifi.id, slots: slots), .askReplace(main: "mac", second: "desk"))
        XCTAssertEqual(CameraCardRules.use(wifi.id, slots: CameraSlots(main: nil, second: nil)), .becomeMain)
        let with = CameraSlots(main: "mac", second: wifi.id)
        XCTAssertTrue(CameraCardRules.canMakeMain(wifi.id, slots: with))
        XCTAssertEqual(CameraCardRules.makingMain(wifi.id, slots: with), CameraSlots(main: wifi.id, second: "mac"), "the slots stay distinct")
        XCTAssertTrue(CameraCardRules.canStopUsing("mac", slots: with))
        XCTAssertTrue(CameraCardRules.canStopUsing(wifi.id, slots: with))
        let cards = CameraCardRules.cards(sources: [mac, wifi], slots: with)
        XCTAssertEqual(cards.map(\.badge), ["Main", "In use"])
    }
}
