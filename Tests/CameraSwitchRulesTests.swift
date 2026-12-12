import XCTest

// Spec: studio-recording R18.10 (the Camera pop-out is a switch and a source list; no "Who sees my camera").
final class CameraSwitchRulesTests: XCTestCase {

    func testOnlyTwoStatesRemainAndOlderSavesReadAsEveryoneAndMe() {
        XCTAssertEqual(CameraState.everyoneAndMe.simplified, .everyoneAndMe)
        XCTAssertEqual(CameraState.onlyEveryone.simplified, .everyoneAndMe)
        XCTAssertEqual(CameraState.onlyMe.simplified, .everyoneAndMe)
        XCTAssertEqual(CameraState.off.simplified, .off)
    }

    func testALayoutSavedWithOnlyTheMeetingResolvesToEveryoneAndMe() {
        var t = LayoutTemplate(name: "Old")
        let fallback = MeetingSetup.Values(cameraState: .onlyMe, cameraPiece: LayoutCamera(), share: ShareTarget())
        t.cameraState = .onlyEveryone
        XCTAssertEqual(t.setupValues(fallback: fallback).cameraState, .everyoneAndMe)
        t.cameraState = nil
        XCTAssertEqual(t.setupValues(fallback: fallback).cameraState, .everyoneAndMe, "the fallback is read the same way")
        t.cameraState = .off
        XCTAssertEqual(t.setupValues(fallback: fallback).cameraState, .off)
    }

    // The camera starts on at every launch, like auto-record.
    func testLaunchTurnsTheCameraOn() {
        var lib = LayoutLibrary(templates: LayoutLibrary.starters())
        let i = lib.templates.firstIndex { $0.starter == LayoutLibrary.leaveAlone }!
        lib.templates[i].cameraState = .off
        let out = LaunchDefaults.applying(to: lib, cameraAvailable: true)
        XCTAssertEqual(out.active?.cameraState, .everyoneAndMe)
    }

    func testTheSwitchStates() {
        typealias R = CameraPanelRules
        // No camera device: off, disabled, with the words.
        let none = R.cameraSwitch(noDevice: true, cameraOff: false, shareIsNothing: false)
        XCTAssertFalse(none.isOn); XCTAssertFalse(none.enabled); XCTAssertEqual(none.note, "No camera found.")
        // Camera on, share on: switch on, can turn off.
        let on = R.cameraSwitch(noDevice: false, cameraOff: false, shareIsNothing: false)
        XCTAssertTrue(on.isOn); XCTAssertTrue(on.enabled); XCTAssertNil(on.note)
        // Camera off: switch off, can turn on, whatever the share.
        let off = R.cameraSwitch(noDevice: false, cameraOff: true, shareIsNothing: true)
        XCTAssertFalse(off.isOn); XCTAssertTrue(off.enabled)
        // Share off: the camera is the whole picture, so it cannot be turned off (an empty picture).
        let alone = R.cameraSwitch(noDevice: false, cameraOff: false, shareIsNothing: true)
        XCTAssertTrue(alone.isOn); XCTAssertFalse(alone.enabled); XCTAssertNotNil(alone.note)
    }

    func testTheSourceListFoldsAwayWithTheCameraOffOrNoDevice() {
        XCTAssertTrue(CameraPanelRules.showsSources(noDevice: false, cameraOff: false))
        XCTAssertFalse(CameraPanelRules.showsSources(noDevice: false, cameraOff: true))
        XCTAssertFalse(CameraPanelRules.showsSources(noDevice: true, cameraOff: false))
    }

    // The look moved to the recording studio: only with share on (share off is the plain full frame, R18.7).
    func testTheLookControlsShowOnlyWithShareOn() {
        XCTAssertTrue(StudioSettingsRules.showsCameraLook(sharing: true))
        XCTAssertFalse(StudioSettingsRules.showsCameraLook(sharing: false))
        XCTAssertTrue(RecordLiteRules.showsCameraLookLink(sharing: true))
        XCTAssertFalse(RecordLiteRules.showsCameraLookLink(sharing: false))
        XCTAssertEqual(StudioSettingsRules.cameraLookTitle, "Your camera in the recording")
    }

    func testTheCameraMenuIsTheCamerasThenStopVideo() {
        let menu = MeetingBarModel.cameraMenu(videoStopped: false, cameras: [.item("FaceTime HD") {}], toggleVideo: {})
        XCTAssertEqual(menu.map(\.title).last, "Stop video")
        XCTAssertEqual(menu.first?.title, "FaceTime HD")
        XCTAssertFalse(menu.map(\.title).contains("Only me"), "no Who sees my camera states")
        XCTAssertEqual(MeetingBarModel.cameraMenu(videoStopped: true, toggleVideo: {}).map(\.title), ["Start video"])
    }
}
