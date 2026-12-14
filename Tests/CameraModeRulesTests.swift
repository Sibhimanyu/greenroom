import XCTest

// Spec: studio-recording R45, Home's Camera pop-out: one camera, two cameras, or auto-switch.
final class CameraModeRulesTests: XCTestCase {
    private let wifi = Camera2Rules.wifiPhoneUID
    private let mac = CameraSource(id: "mac", name: "MacBook Pro Camera", kind: .builtIn)
    private let usb = CameraSource(id: "usb", name: "USB camera", kind: .external)
    private let deskA = CameraSource(id: "deskA", name: "MacBook Pro Desk View Camera", kind: .deskView)
    private let deskB = CameraSource(id: "deskB", name: "iPhone Desk View Camera", kind: .deskView)
    private var phone: CameraSource { CameraSource(id: wifi, name: "Phone (Wi-Fi)", kind: .phoneOverWiFi) }
    private func state(main: String? = "mac", second: String = "", list: [String] = [], arrangement: CameraArrangement? = nil)
        -> CameraModeRules.State {
        CameraModeRules.State(main: main, second: second, switchList: list, arrangement: arrangement)
    }

    // Spec: studio-recording R45.5
    func testModeIsReadFromSavedState() {
        XCTAssertEqual(CameraModeRules.mode(autoSwitchOn: true, arrangement: nil), .auto)
        XCTAssertEqual(CameraModeRules.mode(autoSwitchOn: true, arrangement: .sideBySide), .auto)
        XCTAssertEqual(CameraModeRules.mode(autoSwitchOn: false, arrangement: .sideBySide), .two)
        XCTAssertEqual(CameraModeRules.mode(autoSwitchOn: false, arrangement: nil), .one)
    }

    // Spec: studio-recording R45.5
    func testModesAvailable() {
        XCTAssertEqual(CameraModeRules.available(usable: []), [.one])
        XCTAssertEqual(CameraModeRules.available(usable: [mac]), [.one])
        // A phone is a camera for Two cameras, but auto-switch needs two device cameras.
        XCTAssertEqual(CameraModeRules.available(usable: [mac, phone]), [.one, .two])
        XCTAssertEqual(CameraModeRules.available(usable: [mac, usb]), [.one, .two, .auto])
        XCTAssertFalse(CameraModeRules.showsModeRow(available: [.one]))
        XCTAssertTrue(CameraModeRules.showsModeRow(available: [.one, .two]))
        // The saved mode stays offered after a camera is unplugged (its picker says "(not available)").
        XCTAssertEqual(CameraModeRules.available(usable: [mac], saved: .two), [.one, .two])
        XCTAssertEqual(CameraModeRules.available(usable: [mac], saved: .auto), [.one, .auto])
    }

    // Spec: studio-recording R45.2 (the live failure: the saved switch list held every camera, Desk Views included)
    func testSavedSwitchListDoesNotBringDeskViewsBackWhileAutoIsOff() {
        let all = [mac, usb, deskA, deskB, phone]
        let saved = state(main: "mac", list: ["mac", "usb", "deskA", "deskB", wifi])
        let used = CameraModeRules.inUse(mode: .one, state: saved)
        XCTAssertEqual(used, ["mac"])
        XCTAssertEqual(CameraModeRules.usable(all, inUse: used).map(\.id), ["mac", "usb", wifi])
        // Two cameras: only the two really used count.
        let two = state(main: "mac", second: "usb", list: ["mac", "usb", "deskA", "deskB", wifi], arrangement: .sideBySide)
        XCTAssertEqual(CameraModeRules.usable(all, inUse: CameraModeRules.inUse(mode: .two, state: two)).map(\.id), ["mac", "usb", wifi])
    }

    // Spec: studio-recording R45.2 (a Desk View that is the current main camera shows, as that one selected row)
    func testADeskViewThatIsInUseStaysAsItsOwnRow() {
        let all = [mac, deskA, deskB]
        let used = CameraModeRules.inUse(mode: .one, state: state(main: "deskA"))
        XCTAssertEqual(CameraModeRules.usable(all, inUse: used).map(\.id), ["mac", "deskA"])
    }

    // Spec: studio-recording R45.4
    func testAutoUsesOnlyTheFirstTwoOfTheList() {
        let used = CameraModeRules.inUse(mode: .auto, state: state(list: ["mac", "usb", "deskA"]))
        XCTAssertEqual(used, ["mac", "usb"])
    }

    // Spec: studio-recording R45.3
    func testPickersNeverOfferTheSameCameraTwice() {
        let first = CameraModeRules.picker(sources: [mac, usb, phone], selected: "mac", other: "usb", deviceOnly: false, missingName: nil)
        XCTAssertEqual(first.options.map(\.id), ["mac", wifi])
        XCTAssertEqual(first.title, "MacBook Pro Camera")
        let second = CameraModeRules.picker(sources: [mac, usb, phone], selected: "usb", other: "mac", deviceOnly: false, missingName: nil)
        XCTAssertEqual(second.options.map(\.id), ["usb", wifi])
        XCTAssertEqual(second.options.filter(\.selected).map(\.id), ["usb"])
    }

    // Spec: studio-recording R45.4
    func testAutoPickersOfferDeviceCamerasOnly() {
        let p = CameraModeRules.picker(sources: [mac, usb, phone], selected: "mac", other: "", deviceOnly: true, missingName: nil)
        XCTAssertEqual(p.options.map(\.id), ["mac", "usb"])
    }

    // Spec: studio-recording R45.6
    func testAPickedCameraThatIsUnpluggedSaysSo() {
        let p = CameraModeRules.picker(sources: [mac], selected: "gone", other: "mac", deviceOnly: false, missingName: "Studio Display Camera")
        XCTAssertTrue(p.missing)
        XCTAssertEqual(p.title, "Studio Display Camera (not available)")
        XCTAssertTrue(p.options.isEmpty)
        let none = CameraModeRules.picker(sources: [mac, usb], selected: "", other: "mac", deviceOnly: false, missingName: nil)
        XCTAssertFalse(none.missing)
        XCTAssertEqual(none.title, "Choose a camera")
    }

    // Spec: studio-recording R45.5
    func testChoosingOneCameraTrimsTheListAndTurnsAutoAndTheArrangementOff() {
        let from = state(main: "mac", second: "usb", list: ["mac", "usb", "deskA"], arrangement: .sideBySide)
        let change = CameraModeRules.change(to: .one, state: from, usable: [mac, usb])
        XCTAssertEqual(change, CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["mac"], camera2UID: nil, arrangement: nil))
    }

    // Spec: studio-recording R45.3, R45.5
    func testChoosingTwoCamerasPicksASecondAndSendsBoth() {
        let change = CameraModeRules.change(to: .two, state: state(main: "mac"), usable: [mac, usb, phone])
        XCTAssertEqual(change, CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["mac"], camera2UID: "usb",
                                                      arrangement: .sideBySide))
        // A saved second camera is kept; an arrangement the owner chose in Settings is kept.
        let kept = CameraModeRules.change(to: .two, state: state(main: "mac", second: wifi, arrangement: .corner),
                                          usable: [mac, usb, phone])
        XCTAssertEqual(kept.camera2UID, wifi)
        XCTAssertEqual(kept.arrangement, .corner)
    }

    // Spec: studio-recording R45.4, R45.5
    func testChoosingAutoSwitchWritesExactlyTwoDeviceCameras() {
        let change = CameraModeRules.change(to: .auto, state: state(main: "mac", second: "usb", arrangement: .sideBySide),
                                            usable: [mac, usb, phone])
        XCTAssertEqual(change, CameraModeRules.Change(autoSwitchOn: true, cameraUIDs: ["mac", "usb"], camera2UID: nil, arrangement: nil))
        // A phone as the main camera is not a device camera: auto starts from the Mac's cameras.
        let fromPhone = CameraModeRules.change(to: .auto, state: state(main: wifi), usable: [mac, usb, phone])
        XCTAssertEqual(fromPhone.cameraUIDs, ["mac", "usb"])
    }

    // Spec: studio-recording R45.5 (leaving auto-switch: one of its two cameras stays the main camera)
    func testLeavingAutoKeepsItsCamerasForTwo() {
        let from = state(main: "mac", list: ["usb", "mac"])
        let change = CameraModeRules.change(to: .two, state: state(main: "usb", list: ["usb", "mac"]), usable: [mac, usb])
        XCTAssertEqual(change.cameraUIDs, ["usb"])
        XCTAssertEqual(change.camera2UID, "mac")
        XCTAssertFalse(change.autoSwitchOn)
        _ = from
    }

    // Spec: studio-recording R45.3, R45.4
    func testPicksInEachMode() {
        let two = state(main: "mac", second: "usb", arrangement: .corner)
        XCTAssertEqual(CameraModeRules.pick("phone", slot: 1, mode: .two, state: two).camera2UID, "phone")
        XCTAssertEqual(CameraModeRules.pick("usb", slot: 0, mode: .two, state: two),
                       CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["usb"], camera2UID: "mac", arrangement: .corner))
        let auto = state(main: "mac", list: ["mac", "usb", "deskA"])
        XCTAssertEqual(CameraModeRules.pick("cam3", slot: 1, mode: .auto, state: auto),
                       CameraModeRules.Change(autoSwitchOn: true, cameraUIDs: ["mac", "cam3"], camera2UID: nil, arrangement: nil))
        XCTAssertEqual(CameraModeRules.pick("usb", slot: 0, mode: .one, state: state()).cameraUIDs, ["usb"])
    }

    // Spec: studio-recording R45.1
    func testWords() {
        XCTAssertEqual(CameraMode.allCases.map(\.title), ["One camera", "Two cameras", "Auto-switch"])
        XCTAssertEqual(CameraMode.one.caption(), "The meeting sees this camera.")
        XCTAssertEqual(CameraModeRules.headerValue(mode: .one, mainName: nil), "No camera found")
        XCTAssertEqual(CameraModeRules.headerValue(mode: .auto, mainName: "x"), "Auto-switch")
    }

    // Spec: studio-recording R45.8
    func testTappingTheCheckedCameraTurnsTheCameraOff() {
        XCTAssertEqual(CameraModeRules.tap("mac", slot: 0, mode: .one, state: state(main: "mac")), .cameraOff)
        // Another camera is just picked (and turns the camera on).
        XCTAssertEqual(CameraModeRules.tap("usb", slot: 0, mode: .one, state: state(main: "mac")),
                       .change(CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["usb"], camera2UID: nil, arrangement: nil)))
        // Off (no main camera): any tap picks.
        XCTAssertEqual(CameraModeRules.tap("mac", slot: 0, mode: .one, state: state(main: nil)),
                       .change(CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["mac"], camera2UID: nil, arrangement: nil)))
    }

    // Spec: studio-recording R45.8
    func testTwoAndAutoGoOffOnlyWhenBothAreDeselected() {
        let two = state(main: "mac", second: "usb", arrangement: .corner)
        XCTAssertEqual(CameraModeRules.tap("usb", slot: 1, mode: .two, state: two),
                       .change(CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["mac"], camera2UID: "", arrangement: .corner)))
        XCTAssertEqual(CameraModeRules.tap("mac", slot: 0, mode: .two, state: two),
                       .change(CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["usb"], camera2UID: "", arrangement: .corner)))
        XCTAssertEqual(CameraModeRules.tap("mac", slot: 0, mode: .two, state: state(main: "mac", second: "", arrangement: .corner)), .cameraOff)
        let auto = state(main: "mac", list: ["mac", "usb"])
        XCTAssertEqual(CameraModeRules.tap("usb", slot: 1, mode: .auto, state: auto),
                       .change(CameraModeRules.Change(autoSwitchOn: true, cameraUIDs: ["mac"], camera2UID: nil, arrangement: nil)))
        XCTAssertEqual(CameraModeRules.tap("mac", slot: 0, mode: .auto, state: state(main: "mac", list: ["mac"])), .cameraOff)
    }

    // Spec: studio-recording R45.8
    func testOffWords() {
        XCTAssertEqual(CameraModeRules.headerValue(mode: .two, mainName: "x", off: true), "Off")
        XCTAssertEqual(CameraModeRules.caption(mode: .one, off: true, showsModeRow: true), "Your camera is off. Pick a camera to turn it on.")
        XCTAssertNil(CameraModeRules.caption(mode: .one, off: false, showsModeRow: false))
        XCTAssertEqual(CameraModeRules.caption(mode: .two, off: false, showsModeRow: false), CameraMode.two.caption())
        XCTAssertFalse(CameraModeRules.showsModeRow(available: [.one, .two], off: true))
        XCTAssertTrue(CameraModeRules.showsModeRow(available: [.one, .two], off: false))
        XCTAssertEqual(CameraModeRules.clickAgainHelp, "Click again to turn the camera off")
    }

    // Spec: owner 2026-12-14, the selected mode tile tapped again turns the camera off.
    func testTheSelectedModeTappedAgainTurnsTheCameraOff() {
        let state = CameraModeRules.State(main: nil, second: "", switchList: [], arrangement: nil)
        XCTAssertEqual(CameraModeRules.tapMode(.one, current: .one, state: state, usable: []), .cameraOff)
        XCTAssertEqual(CameraModeRules.tapMode(.two, current: .two, state: state, usable: []), .cameraOff)
    }
    func testAnotherModeTileChangesTheMode() {
        let state = CameraModeRules.State(main: nil, second: "", switchList: [], arrangement: nil)
        XCTAssertEqual(CameraModeRules.tapMode(.two, current: .one, state: state, usable: []),
                       .change(CameraModeRules.change(to: .two, state: state, usable: [])))
    }
}
