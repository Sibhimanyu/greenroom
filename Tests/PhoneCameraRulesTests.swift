import XCTest

// Spec: studio-recording R42, a phone added in Settings > Devices is a normal camera.
final class PhoneCameraRulesTests: XCTestCase {
    private let wifi = Camera2Rules.wifiPhoneUID
    private let mac = CameraSource(id: "mac", name: "MacBook Pro Camera", kind: .builtIn)
    private let usb = CameraSource(id: "usb", name: "USB camera", kind: .external)
    private var phone: CameraSource { CameraSource(id: wifi, name: "Sibhi\u{2019}s iPhone (Wi-Fi)", kind: .phoneOverWiFi) }

    // Spec: studio-recording R42.2
    func testMainWinsTheRoute() {
        XCTAssertEqual(PhoneCameraRules.route(mainIsPhone: true, secondIsPhone: false), .stage)
        XCTAssertEqual(PhoneCameraRules.route(mainIsPhone: false, secondIsPhone: true), .secondCamera)
        XCTAssertEqual(PhoneCameraRules.route(mainIsPhone: true, secondIsPhone: true), .stage)
        XCTAssertEqual(PhoneCameraRules.route(mainIsPhone: false, secondIsPhone: false), .nobody)
    }

    // Spec: studio-recording R42.2
    func testStaleness() {
        XCTAssertTrue(PhoneCameraRules.isFresh(age: 0.5))
        XCTAssertFalse(PhoneCameraRules.isFresh(age: 2))
        XCTAssertFalse(PhoneCameraRules.isFresh(age: nil))
    }

    // Spec: studio-recording R42.2
    func testSavedMainIsTheFirstEntry() {
        XCTAssertTrue(PhoneCameraRules.isSavedMain([wifi, "mac"]))
        XCTAssertFalse(PhoneCameraRules.isSavedMain(["mac", wifi]))
        XCTAssertFalse(PhoneCameraRules.isSavedMain([]))
    }

    // Spec: studio-recording R42.2
    func testInUseNeedsAConnectedPhone() {
        XCTAssertTrue(PhoneCameraRules.inUse(mainInUse: true, secondNeeded: false, connected: true))
        XCTAssertTrue(PhoneCameraRules.inUse(mainInUse: false, secondNeeded: true, connected: true))
        XCTAssertFalse(PhoneCameraRules.inUse(mainInUse: true, secondNeeded: true, connected: false))
        XCTAssertFalse(PhoneCameraRules.inUse(mainInUse: false, secondNeeded: false, connected: true))
    }

    // Spec: studio-recording R42.4
    func testMainChangeSaysOnlyForTheSavedMain() {
        XCTAssertEqual(PhoneCameraRules.mainChange(phoneIsSavedMain: true, wasConnected: true, isConnected: false), .lost)
        XCTAssertEqual(PhoneCameraRules.mainChange(phoneIsSavedMain: true, wasConnected: false, isConnected: true), .back)
        XCTAssertEqual(PhoneCameraRules.mainChange(phoneIsSavedMain: false, wasConnected: true, isConnected: false), .none)
        XCTAssertEqual(PhoneCameraRules.mainChange(phoneIsSavedMain: true, wasConnected: true, isConnected: true), .none)
    }

    // Spec: studio-recording R42.4
    func testLines() {
        XCTAssertEqual(PhoneCameraRules.lostMainLine(phoneName: "iPhone", fallbackName: "MacBook Pro Camera"),
                       "iPhone disconnected. Using MacBook Pro Camera until it connects again.")
        XCTAssertTrue(PhoneCameraRules.lostMainLine(phoneName: "iPhone", fallbackName: nil).contains("no other camera"))
        XCTAssertTrue(PhoneCameraRules.backMainLine(phoneName: "iPhone").contains("main camera again"))
        XCTAssertTrue(PhoneCameraRules.oneAtATimeLine.contains("One phone sends at a time"))
    }

    // Spec: studio-recording R42.2 (the server listens for a phone in either slot)
    func testServerListensForEitherSlot() {
        XCTAssertTrue(WifiCamRules.shouldListen(saved: "", mainChoices: [wifi, "mac"], pairing: false, phoneConnected: false))
        XCTAssertTrue(WifiCamRules.shouldListen(saved: wifi, mainChoices: ["mac"], pairing: false, phoneConnected: false))
        XCTAssertFalse(WifiCamRules.shouldListen(saved: "", mainChoices: ["mac", wifi], pairing: false, phoneConnected: false), "only the first entry is the main camera")
        XCTAssertTrue(WifiCamRules.canBeMainCamera(wifi))
    }

    // Spec: studio-recording R42.6
    func testMainRowsListEveryCameraAndCheckTheChosenOne() {
        let rows = PhoneCameraRules.mainRows([mac, usb, phone], main: "mac")
        XCTAssertEqual(rows.map(\.id), ["mac", "usb", wifi])
        XCTAssertEqual(rows.filter(\.selected).map(\.id), ["mac"])
        XCTAssertEqual(PhoneCameraRules.mainRows([mac, phone], main: wifi).filter(\.selected).map(\.id), [wifi])
    }

    // Spec: studio-recording R42.6 (R45 replaced the second list and the "meeting sees" line)
    func testFacingSwitchNeedsTwoDeviceCameras() {
        XCTAssertFalse(PhoneCameraRules.showsFacingSwitch(sources: [mac]))
        XCTAssertFalse(PhoneCameraRules.showsFacingSwitch(sources: [mac, phone]), "a phone over Wi-Fi is not one of the cameras it cuts between")
        XCTAssertTrue(PhoneCameraRules.showsFacingSwitch(sources: [mac, usb]))
    }

    // Spec: studio-recording R42.7
    func testHomeQuickListLeavesOutDeskViewUnlessInUse() {
        let desk = CameraSource(id: "desk", name: "MacBook Pro Desk View Camera", kind: .deskView)
        let all = [mac, desk, usb]
        XCTAssertEqual(PhoneCameraRules.quickList(all, inUse: ["mac"]).map(\.id), ["mac", "usb"])
        XCTAssertEqual(PhoneCameraRules.quickList(all, inUse: ["desk"]).map(\.id), ["mac", "desk", "usb"])
        XCTAssertEqual(PhoneCameraRules.quickList([desk], inUse: []).map(\.id), [])
    }

    // Spec: studio-recording R42.7
    func testHomeOffersAddAPhoneOnlyWithNoPhoneConnected() {
        XCTAssertTrue(PhoneCameraRules.homeOffersAddPhone(phoneConnected: false))
        XCTAssertFalse(PhoneCameraRules.homeOffersAddPhone(phoneConnected: true))
    }

    // MARK: R49.5 the camera in use now

    private var macCam: CameraSource { CameraSource(id: "mac", name: "MacBook Pro Camera", kind: .builtIn) }
    private var usbCam: CameraSource { CameraSource(id: "usb", name: "USB", kind: .external) }
    private var wifiCam: CameraSource { CameraSource(id: "wifi.1", name: "Sibhimanyu\u{2019}s iPhone", kind: .phoneOverWiFi) }

    /// R113: the camera in use is `CameraSetup.main` (the Stage's answer), named by `CameraInUseRules`.
    private func inUse(saved: String?, _ sources: [CameraSource], live: Set<String>) -> CameraInUseRules.Result {
        var director = CameraDirectorSettings()
        director.cameraUIDs = saved.map { [$0] } ?? []
        let devices = CameraSetup.Devices(listing: sources, liveWifi: live)
        return CameraInUseRules.resolve(main: CameraSetup(director: director).main(devices), saved: saved, sources: sources,
                                        livePhoneIDs: live)
    }

    // Spec: studio-recording R49.5
    func testAwayPhonesAreNotListedAndConnectedOnesAre() {
        XCTAssertEqual(CameraInUseRules.listable([macCam, wifiCam], livePhoneIDs: []).map(\.id), ["mac"])
        XCTAssertEqual(CameraInUseRules.listable([macCam, wifiCam], livePhoneIDs: ["wifi.1"]).map(\.id), ["mac", "wifi.1"])
    }

    // Spec: studio-recording R49.5
    func testASavedPhoneThatIsAwayStandsInWithOneLine() {
        let r = inUse(saved: "wifi.1", [macCam, usbCam, wifiCam], live: [])
        XCTAssertEqual(r.id, "mac")
        XCTAssertEqual(r.name, "MacBook Pro Camera")
        XCTAssertEqual(r.awayNote, "Sibhimanyu\u{2019}s iPhone isn\u{2019}t connected. Using MacBook Pro Camera until it is.")
    }

    // Spec: studio-recording R49.5
    func testTheSavedPhoneIsUsedAgainWhenItConnects() {
        let r = inUse(saved: "wifi.1", [macCam, wifiCam], live: ["wifi.1"])
        XCTAssertEqual(r, CameraInUseRules.Result(id: "wifi.1", name: "Sibhimanyu\u{2019}s iPhone", awayNote: nil))
    }

    // Spec: studio-recording R49.5
    func testOtherSavedChoicesAndNoCameraAtAll() {
        XCTAssertEqual(inUse(saved: "usb", [macCam, usbCam], live: []).id, "usb")
        let gone = inUse(saved: "unplugged", [macCam], live: [])
        XCTAssertEqual(gone.id, "mac"); XCTAssertNil(gone.awayNote, "an unplugged Mac camera has no phone line")
        XCTAssertEqual(inUse(saved: nil, [usbCam], live: []).id, "usb")
        let none = inUse(saved: "wifi.1", [wifiCam], live: [])
        XCTAssertNil(none.id)
        XCTAssertEqual(none.awayNote, "Sibhimanyu\u{2019}s iPhone isn\u{2019}t connected.")
    }
}
