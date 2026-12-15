import XCTest

// Spec: studio-recording R113, "which camera is filming?" has ONE answer (`CameraSetup.main`): the surfaces' own
// wording, tick and enabled functions agree with what the Stage films. Fake lists only; nothing touches a device.
final class OneAnswerCamerasTests: XCTestCase {
    private let mac = CameraSource(id: "mac", name: "MacBook Camera", kind: .builtIn)
    private let usb = CameraSource(id: "usb", name: "USB Cam", kind: .external)
    private var phoneID: String { Camera2Rules.wifiDeviceUID("p1") }
    private var phone: CameraSource { CameraSource(id: phoneID, name: "Sibhi\u{2019}s iPhone", kind: .phoneOverWiFi) }

    private func setup(list: [String] = [], second: String = "", auto: Bool = false) -> CameraSetup {
        var d = CameraDirectorSettings(); d.cameraUIDs = list; d.enabled = auto
        return CameraSetup(director: d, second: second)
    }

    /// What each surface says, from the same held list, read through its own function.
    private struct Surfaces {
        var chip: String?, homeInUse: String?, stage: [String], slotsMain: String?, modeMain: String?, recordTicks: [String]
        var hasCamera: Bool
    }
    private func surfaces(_ s: CameraSetup, _ sources: [CameraSource], live: Set<String>) -> Surfaces {
        let devices = CameraSetup.Devices(listing: sources, liveWifi: live)
        let inUse = CameraInUseRules.resolve(main: s.main(devices), saved: s.director.cameraUIDs.first, sources: sources, livePhoneIDs: live)
        return Surfaces(chip: inUse.name, homeInUse: inUse.id, stage: s.stageCameras(devices, cameraRuns: true),
                        slotsMain: s.slots(devices).main, modeMain: s.modeState(devices, cameraRuns: true).main,
                        recordTicks: RecordCameraRules.selected(s.modeState(devices, cameraRuns: true), off: false),
                        hasCamera: inUse.id != nil)
    }

    // Spec: studio-recording R113.1
    func testFirstCameraOfTheListUnpluggedEverySurfaceNamesTheOneTheStageFilms() {
        let r = surfaces(setup(list: ["unplugged", "usb"]), [mac, usb], live: [])
        XCTAssertEqual(r.homeInUse, "usb"); XCTAssertEqual(r.chip, "USB Cam")
        XCTAssertEqual(r.stage, ["usb"]); XCTAssertEqual(r.slotsMain, "usb"); XCTAssertEqual(r.modeMain, "usb")
        XCTAssertEqual(r.recordTicks, ["usb"])
        // The old chip rule named the stand-in (the Mac's camera) here while the Stage filmed the USB one.
    }

    // Spec: studio-recording R113.1
    func testNothingSavedIsConnectedTheStandInIsTheSameEverywhere() {
        let r = surfaces(setup(list: ["gone"]), [usb, mac], live: [])
        XCTAssertEqual([r.homeInUse, r.slotsMain, r.modeMain, r.stage.first], ["mac", "mac", "mac", "mac"])
    }

    // Spec: studio-recording R113.1
    func testAutoSwitchOffTheStageFilmsTheMainCameraNotTheBuiltInOne() {
        // applyCameraDirectorLive used the built-in camera here; it now reads the main camera (Settings' pick).
        let s = setup(list: ["usb", "mac"], auto: false)
        let devices = CameraSetup.Devices(listing: [mac, usb], liveWifi: [])
        XCTAssertEqual(s.stageCameras(devices, cameraRuns: true), ["usb"])
        XCTAssertEqual(s.main(devices), "usb")
    }

    // Spec: studio-recording R113.2
    func testRecordListTicksOnlyTheCamerasInUse() {
        let away = setup(list: ["mac"], second: phoneID)
        let r = surfaces(away, [mac, phone], live: [])
        XCTAssertEqual(r.recordTicks, ["mac"], "the saved phone is away: not ticked")
        let back = surfaces(away, [mac, phone], live: [phoneID])
        XCTAssertEqual(back.recordTicks, ["mac", phoneID], "and it ticks again when it connects")
    }

    // Spec: studio-recording R113.3
    func testNoCameraAtAllIsTheSameForHomeAndTheStage() {
        let onlyAwayPhone = surfaces(setup(list: [phoneID]), [phone], live: [])
        XCTAssertFalse(onlyAwayPhone.hasCamera, "Home no longer counts a phone that is away")
        XCTAssertNil(onlyAwayPhone.slotsMain); XCTAssertEqual(onlyAwayPhone.stage, [])
        XCTAssertTrue(surfaces(setup(), [mac], live: []).hasCamera)
    }

    // Spec: studio-recording R113.4
    func testMakeMainKeepsASecondCameraThatIsAway() {
        let s = setup(list: ["mac"], second: phoneID)
        let devices = CameraSetup.Devices(listing: [mac, usb, phone], liveWifi: [])
        let now = s.slots(devices)
        XCTAssertEqual(now, CameraSlots(main: "mac", second: nil))
        let changes = CameraSetup.changes(from: now, to: CameraSlots(main: "usb", second: nil))
        XCTAssertEqual(changes, [.pickMain("usb")], "the second is not written when it did not move")
        var next = s
        for c in changes { next.apply(c, devices: devices) }
        XCTAssertEqual(next.second, phoneID, "the phone is still the saved second")
        XCTAssertEqual(next.effectiveSecond(CameraSetup.Devices(listing: [mac, usb, phone], liveWifi: [phoneID])), phoneID)
    }

    // Spec: studio-recording R113.4
    func testStoppingTheSecondAndSwappingStillWrite() {
        let both = CameraSlots(main: "mac", second: "usb")
        XCTAssertEqual(CameraSetup.changes(from: both, to: CameraSlots(main: "mac", second: nil)), [.pickSecond("")])
        XCTAssertEqual(CameraSetup.changes(from: both, to: CameraSlots(main: "usb", second: "mac")), [.pickMain("usb"), .pickSecond("mac")])
        XCTAssertEqual(CameraSetup.changes(from: both, to: both), [])
    }

    // Spec: studio-recording R113.5
    func testTheMeetingToolbarTicksTheCameraInUseAndAPickBecomesTheMainCamera() {
        let zoom: [MeetingCameraRules.Device] = [(id: "zoom-1", name: "USB Cam"), (id: "mac", name: "MacBook Camera")]
        XCTAssertEqual(MeetingCameraRules.selectedID(zoom: zoom, inUse: (id: "usb", name: "USB Cam")), "zoom-1", "by name")
        XCTAssertEqual(MeetingCameraRules.selectedID(zoom: zoom, inUse: (id: "mac", name: "x")), "mac", "by id")
        XCTAssertNil(MeetingCameraRules.selectedID(zoom: zoom, inUse: (id: "other", name: "Other")), "no tick beats a wrong one")
        XCTAssertNil(MeetingCameraRules.selectedID(zoom: zoom, inUse: nil))
        let local: [MeetingCameraRules.Device] = [(id: "usb", name: "USB Cam"), (id: "mac", name: "MacBook Camera")]
        XCTAssertEqual(MeetingCameraRules.localUID(forPickedID: "zoom-1", name: "USB Cam", among: local), "usb")
        XCTAssertNil(MeetingCameraRules.localUID(forPickedID: "virtual", name: "Zoom Virtual", among: local))
    }

    // Spec: studio-recording R113.5
    func testAPickFromTheMenuAndAPickOnHomeWriteTheSameSetup() {
        let state = setup(list: ["mac"]).modeState(CameraSetup.Devices(listing: [mac, usb], liveWifi: []), cameraRuns: true)
        let change = CameraModeRules.pick("usb", slot: 0, mode: .one, state: state)
        var s = setup(list: ["mac"])
        s.apply(.mode(change), devices: CameraSetup.Devices(listing: [mac, usb], liveWifi: []))
        XCTAssertEqual(s.director.cameraUIDs, ["usb"])
    }
}
