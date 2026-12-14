import XCTest

// Spec: studio-recording R74, the one camera setup (fake device lists, no system looked at).
final class CameraSetupTests: XCTestCase {
    private let mac = "mac", usb = "usb", cont = "cont"
    private var wifi: String { Camera2Rules.wifiDeviceUID("p1") }

    private func devices(_ available: [String], live: Set<String> = []) -> CameraSetup.Devices {
        CameraSetup.Devices(available: available, fallback: available.first, liveWifi: live)
    }
    private func setup(list: [String] = [], second: String = "", auto: Bool = false, arrangement: CameraArrangement? = nil) -> CameraSetup {
        var d = CameraDirectorSettings(); d.cameraUIDs = list; d.enabled = auto
        return CameraSetup(director: d, second: second, arrangement: arrangement)
    }

    // Spec: studio-recording R74.1
    func testMainIsTheFirstConnectedCameraOfTheListElseTheFallback() {
        let d = devices([mac, usb])
        XCTAssertEqual(setup(list: [usb, mac]).main(d), usb)
        XCTAssertEqual(setup(list: ["gone", usb]).main(d), usb, "an unplugged camera is skipped")
        XCTAssertEqual(setup(list: ["gone"]).main(d), mac, "nothing saved is connected: the fallback")
        XCTAssertNil(setup().main(CameraSetup.Devices(available: [], fallback: nil)))
    }

    // Spec: studio-recording R74.1
    func testMainCameraIsTheSameWhenTheCameraIsOff() {
        let d = devices([mac, usb]); let s = setup(list: [usb])
        XCTAssertEqual(s.main(d), usb)
        XCTAssertEqual(s.stageCameras(d, cameraRuns: false), [])
        XCTAssertNil(s.modeState(d, cameraRuns: false).main, "Off is nothing selected for the mode rules")
        XCTAssertEqual(s.modeState(d, cameraRuns: true).main, usb)
        XCTAssertEqual(s.main(d), usb, "the saved choice is untouched")
    }

    // Spec: studio-recording R74.1
    func testStageCamerasOpenAllSwitchCamerasOrTheMainAlone() {
        let d = devices([mac, usb, cont])
        XCTAssertEqual(setup(list: [usb, cont], auto: true).stageCameras(d, cameraRuns: true), [usb, cont])
        XCTAssertEqual(setup(list: [usb, cont], auto: false).stageCameras(d, cameraRuns: true), [usb])
        XCTAssertEqual(setup(list: [usb, "gone"], auto: true).stageCameras(d, cameraRuns: true), [usb])
        XCTAssertEqual(setup().stageCameras(d, cameraRuns: true), [mac])
    }

    // Spec: studio-recording R74.2
    func testOneDeviceNeverFillsBothSlots() {
        let d = devices([mac, usb])
        var s = setup(list: [mac], second: usb)
        let notice = s.apply(.pickMain(usb), devices: d)
        XCTAssertEqual(s.main(d), usb); XCTAssertNil(s.effectiveSecond(d))
        XCTAssertEqual(s.second, ""); XCTAssertNotNil(notice)

        var t = setup(list: [mac])
        let refused = t.apply(.pickSecond(mac), devices: d)
        XCTAssertEqual(t.second, ""); XCTAssertNotNil(refused)
        t.apply(.pickSecond(usb), devices: d)
        XCTAssertEqual(t.slots(d), CameraSlots(main: mac, second: usb))
    }

    // Spec: studio-recording R74.2
    func testTickingTheSecondCameraIntoTheCutOrderEmptiesTheSecond() {
        let d = devices([mac, usb])
        var s = setup(list: [mac, usb], second: usb, auto: true)
        XCTAssertEqual(s.effectiveSecond(d), nil, "a switch camera is not a second camera while switching is on")
        var t = setup(list: [mac], second: usb)
        t.apply(.toggleSwitchCamera(usb), devices: d)
        XCTAssertEqual(t.second, usb, "switching off: the list does not count, the second stays")
        t.apply(.pickMain(usb), devices: d)
        XCTAssertEqual(t.second, "")
        s.apply(.toggleSwitchCamera(usb), devices: d)
        XCTAssertFalse(s.director.cameraUIDs.contains(usb))
    }

    // Spec: studio-recording R74.2
    func testPickMainWithAutoSwitchPutsItFirstAndKeepsTheRest() {
        var s = setup(list: [mac, usb], auto: true)
        s.apply(.pickMain(usb), devices: devices([mac, usb]))
        XCTAssertEqual(s.director.cameraUIDs, [usb, mac])
        var t = setup(list: [mac, usb], auto: false)
        t.apply(.pickMain(usb), devices: devices([mac, usb]))
        XCTAssertEqual(t.director.cameraUIDs, [usb])
    }

    // Spec: studio-recording R74.1
    func testUnpluggedSecondCountsAsNoneAndIsKept() {
        let s = setup(list: [mac], second: usb)
        XCTAssertNil(s.effectiveSecond(devices([mac])))
        XCTAssertEqual(s.second, usb)
        XCTAssertEqual(s.effectiveSecond(devices([mac, usb])), usb)
        XCTAssertEqual(s.picture(devices([mac])).plan.arrangement, s.picture(devices([mac])).plan.arrangement)
    }

    // Spec: studio-recording R74.1
    func testSecondChoicesLeaveOutTheMainAndSwitchCameras() {
        let d = devices([mac, usb, cont])
        XCTAssertEqual(setup(list: [mac]).secondChoices(d), [usb, cont])
        XCTAssertEqual(setup(list: [mac, usb], auto: true).secondChoices(d), [cont])
        XCTAssertEqual(setup(list: [mac, usb], auto: false).secondChoices(d), [usb, cont])
    }

    // Spec: studio-recording R74.2
    func testWifiPhoneAsSecondCountsOnlyWhileLiveAndNotMain() {
        let s = setup(list: [mac], second: wifi)
        XCTAssertNil(s.effectiveSecond(devices([mac])))
        XCTAssertEqual(s.effectiveSecond(devices([mac, wifi], live: [wifi])), wifi)
        XCTAssertNil(setup(list: [wifi], second: wifi).effectiveSecond(devices([wifi], live: [wifi])))
    }

    // Spec: studio-recording R74.2
    func testWifiCameraRenamedMovesEverySlotAndRemovedLeavesThem() {
        let old = Camera2Rules.wifiPhoneUID, new = wifi, other = Camera2Rules.wifiDeviceUID("p2")
        var s = setup(list: [old, mac], second: other)
        s.apply(.wifiRenamed(from: old, to: new), devices: devices([mac]))
        XCTAssertEqual(s.director.cameraUIDs, [new, mac])
        var t = setup(list: [mac], second: old)
        t.apply(.wifiRenamed(from: old, to: new), devices: devices([mac]))
        XCTAssertEqual(t.second, new)
        t.apply(.wifiRenamed(from: old, to: new), devices: devices([mac]))
        XCTAssertEqual(t.second, new, "idempotent")

        var r = setup(list: [new, mac], second: other)
        r.apply(.wifiRemoved(new), devices: devices([mac]))
        XCTAssertEqual(r.director.cameraUIDs, [mac]); XCTAssertEqual(r.second, other)
        r.apply(.wifiRemoved(other), devices: devices([mac]))
        XCTAssertEqual(r.second, "")
    }

    // Spec: studio-recording R74.2
    func testImportTakesTheFilesListAndTuningButKeepsTheSecondAndArrangementAndStaysOneToOne() {
        var file = CameraDirectorSettings(); file.cameraUIDs = [usb, usb, mac]; file.enabled = true; file.dwellSeconds = 3
        var s = setup(list: [mac], second: usb, arrangement: .corner)
        s.apply(.imported(file), devices: devices([mac, usb]))
        XCTAssertEqual(s.director.cameraUIDs, [usb, mac])
        XCTAssertEqual(s.director.dwellSeconds, 3)
        XCTAssertEqual(s.second, "", "the imported main took the second camera's device")
        XCTAssertEqual(s.arrangement, .corner)
    }

    // Spec: studio-recording R74.2
    func testTuneNeverChangesTheListOrAutoSwitch() {
        var s = setup(list: [mac, usb], auto: true)
        var t = CameraDirectorSettings(); t.dwellSeconds = 4; t.cameraUIDs = ["x"]; t.enabled = false
        s.apply(.tune(t), devices: devices([mac, usb]))
        XCTAssertEqual(s.director.dwellSeconds, 4)
        XCTAssertEqual(s.director.cameraUIDs, [mac, usb]); XCTAssertTrue(s.director.enabled)
    }

    // Spec: studio-recording R74.3
    func testSavedUnderTheThreeOldKeysAndLoadsBack() {
        let defaults = UserDefaults(suiteName: "CameraSetupTests-\(UUID().uuidString)")!
        let s = setup(list: [mac, usb], second: cont, auto: true, arrangement: .sideBySide)
        s.save(to: defaults)
        XCTAssertEqual(CameraSetup.load(from: defaults), s)
        XCTAssertEqual(defaults.string(forKey: "camera2UID"), cont)
        XCTAssertEqual(defaults.string(forKey: "cameraArrangement"), "sideBySide")
        XCTAssertNotNil(defaults.data(forKey: "cameraDirectorSettings"))
    }

    // Spec: studio-recording R74.3
    func testSaveSinceWritesOnlyWhatChanged() {
        let defaults = UserDefaults(suiteName: "CameraSetupTests-\(UUID().uuidString)")!
        let old = setup(list: [mac], second: usb)
        var next = old
        next.apply(.pickSecond(cont), devices: devices([mac, usb, cont]))
        next.save(to: defaults, since: old)
        XCTAssertEqual(defaults.string(forKey: "camera2UID"), cont)
        XCTAssertNil(defaults.data(forKey: "cameraDirectorSettings"))
    }

    // Spec: studio-recording R74.3
    func testNothingSavedLoadsTheDefaults() {
        let defaults = UserDefaults(suiteName: "CameraSetupTests-\(UUID().uuidString)")!
        XCTAssertEqual(CameraSetup.load(from: defaults), CameraSetup())
    }

    // Spec: studio-recording R74.2
    func testAModeChangeWritesTheListSecondAndArrangementInOneGo() {
        let d = devices([mac, usb])
        var s = setup(list: [mac], second: usb)
        let change = CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: [usb], camera2UID: nil, arrangement: nil)
        let notice = s.apply(.mode(change), devices: d)
        XCTAssertEqual(s.main(d), usb); XCTAssertEqual(s.second, ""); XCTAssertNotNil(notice)
    }
}
