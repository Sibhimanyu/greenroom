import XCTest

/// What Rooms shows against what the engine does (plans/rooms/reports/d26-one-truth.md), on the rules the engine
/// itself calls.
@MainActor final class RoomOneTruthTests: XCTestCase {
    private let phone = "wifi-phone:one"

    func testAnAwayPhoneIsTakenAndFilmedOnceItConnects() {
        XCTAssertTrue(RoomEngineRules.takesCamera(phone, listed: ["built", phone]))
        XCTAssertFalse(RoomEngineRules.takesCamera("gone", listed: ["built", phone]))

        var setup = CameraSetup()
        let away = CameraSetup.Devices(available: ["built"], fallback: "built")
        setup.apply(.mode(CameraModeRules.pick(phone, slot: 0, mode: setup.mode,
                                               state: setup.modeState(away, cameraRuns: true))), devices: away)
        XCTAssertEqual(setup.main(away), "built")
        XCTAssertEqual(setup.main(.init(available: ["built", phone], fallback: "built", liveWifi: [phone])), phone)

        // Picking what is filmed meanwhile still takes the phone's place.
        XCTAssertTrue(RoomEngineRules.changesCamera("built", filmed: "built", saved: phone, off: false))
        XCTAssertFalse(RoomEngineRules.changesCamera("built", filmed: "built", saved: "built", off: false))
        XCTAssertFalse(RoomEngineRules.changesCamera("built", filmed: "built", saved: nil, off: false))
    }

    func testAKeptLayoutWaitsForTheEngineToHaveTheRoom() {
        var restore = RoomLayoutRestore()
        let room = UUID()
        XCTAssertFalse(restore.due(room, engineHasRoom: false))
        XCTAssertFalse(restore.due(room, engineHasRoom: false))
        XCTAssertTrue(restore.due(room, engineHasRoom: true))
        XCTAssertFalse(restore.due(room, engineHasRoom: true))
        // An engine that let go has dropped it.
        XCTAssertFalse(restore.due(room, engineHasRoom: false))
        XCTAssertTrue(restore.due(room, engineHasRoom: true))
    }

    func testEveryBackgroundOfferedIsOneTheCameraKnows() {
        var page = RoomSetupPage(room: SavedRoom(name: "Hall"))
        page.hasOwnPicture = true
        for (id, _) in RoomSetupRules.backgrounds(page) {
            let kind = ["normal", "blur"].contains(id) ? id : "image"
            XCTAssertNotNil(CameraBackground(roomKind: kind), id)
        }
    }

    func testEveryCountdownOfferedIsSavedAndReadBack() throws {
        let name = "one-truth-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for seconds in RoomSetupRules.countdowns {
            SavedSettings.recordingCountdownSeconds.save(seconds, to: defaults)
            XCTAssertEqual(SavedSettings.recordingCountdownSeconds.load(from: defaults), seconds)
        }
    }

    func testRecordOnlyThemIsSaidForNowAndKeptAsItWas() {
        var page = RoomSetupPage(room: SavedRoom(name: "Hall"))
        XCTAssertEqual(RoomSetupRules.recordingLine(page), "Same as my view")
        page.recording = RoomLiveRecording(separate: true, mode: .person(7), people: [.init(id: 7, name: "Asha")])
        XCTAssertEqual(RoomSetupRules.recordingLine(page), "Only Asha, for now")
        XCTAssertFalse(page.setup.separateRecording)
        page.recording = RoomLiveRecording()
        XCTAssertEqual(RoomSetupRules.recordingLine(page), "Same as my view")

        var kept = RoomSetup()
        kept.separateRecording = true
        kept.recordingLayout = .everyone
        page.room.setup = kept
        XCTAssertEqual(RoomSetupRules.recordingLine(page), "Same as my view, for now")
        page.recording = RoomLiveRecording(separate: true, mode: .everyone)
        XCTAssertEqual(RoomSetupRules.recordingLine(page), "Separate: Gallery")
    }

    private func facts(connected: Bool) -> RoomScreenFacts {
        var f = RoomScreenFacts()
        f.isUp = true
        f.knownCameras = [.init(id: "built", name: "MacBook Camera"), .init(id: phone, name: "Asha\u{2019}s iPhone")]
        f.cameras = connected ? f.knownCameras : [f.knownCameras[0]]
        f.phones = [.init(uid: phone, name: "Asha\u{2019}s iPhone", connected: connected, onStage: false, micTurnedOn: false)]
        f.mainCameraID = connected ? phone : "built"
        return f
    }

    func testAnAwayPhoneIsWaitedForAndSaidOnce() {
        var room = SavedRoom(name: "Hall")
        room.cameraUID = phone
        var seen = (id: "", name: "")
        var trouble = RoomTrouble()
        let away = RoomModel.troubleFacts(room, facts(connected: false), camera: &seen)
        XCTAssertEqual(trouble.problem(away)?.text, "Waiting for Asha\u{2019}s iPhone. Using MacBook for now.")
        trouble.dismiss(.cameraGone)
        XCTAssertNil(trouble.problem(away))
        XCTAssertNil(trouble.problem(RoomModel.troubleFacts(room, facts(connected: true), camera: &seen)))

        var page = RoomSetupPage(room: room)
        page.awayPhones = [.init(id: phone, name: "Asha\u{2019}s iPhone")]
        XCTAssertEqual(RoomSetupRules.youLine(page), "Waiting for Asha\u{2019}s iPhone")
    }

    func testACameraUnpluggedBeforeTheRoomOpenedIsSaid() {
        var room = SavedRoom(name: "Hall")
        room.cameraUID = "usb"
        var seen = (id: "", name: "")
        var trouble = RoomTrouble()
        let gone = RoomModel.troubleFacts(room, facts(connected: false), camera: &seen)
        XCTAssertEqual(trouble.problem(gone)?.text, "This room\u{2019}s camera is unplugged. Using MacBook for now.")
    }
}
