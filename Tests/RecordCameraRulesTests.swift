import XCTest

// Spec: studio-recording R81, Record mode's camera pop-out: a plain list of sources, each on or off; the count of
// selected cameras is the number of sources (one or two); the layout is the Recording tile's job.
final class RecordCameraRulesTests: XCTestCase {
    private func state(main: String? = nil, second: String = "", arrangement: CameraArrangement? = nil) -> CameraModeRules.State {
        CameraModeRules.State(main: main, second: second, secondInUse: second, switchList: main.map { [$0] } ?? [], arrangement: arrangement)
    }

    // Spec: studio-recording R81.1
    func testSelectedAreTheMainAndTheSecondInOrder() {
        XCTAssertEqual(RecordCameraRules.selected(state(main: "a", second: "b"), off: false), ["a", "b"])
        XCTAssertEqual(RecordCameraRules.selected(state(main: "a"), off: false), ["a"])
        XCTAssertEqual(RecordCameraRules.selected(state(main: "a", second: "b"), off: true), [], "camera off: nothing is selected")
    }

    // Spec: studio-recording R81.2
    func testTappingWithTheCameraOffTurnsOnOneCamera() {
        guard case .change(let c) = RecordCameraRules.tap("a", state: state(), off: true) else { return XCTFail() }
        XCTAssertEqual(c, CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["a"], camera2UID: "", arrangement: nil))
    }

    func testTappingASecondCameraMakesTwoCameras() {
        guard case .change(let c) = RecordCameraRules.tap("b", state: state(main: "a"), off: false) else { return XCTFail() }
        XCTAssertEqual(c.cameraUIDs, ["a"])
        XCTAssertEqual(c.camera2UID, "b")
        XCTAssertNotNil(c.arrangement, "the picture is Two cameras")
        XCTAssertFalse(c.autoSwitchOn)
    }

    func testTheArrangementAlreadySavedIsKept() {
        guard case .change(let c) = RecordCameraRules.tap("b", state: state(main: "a", arrangement: .corner), off: false) else { return XCTFail() }
        XCTAssertEqual(c.arrangement, .corner)
    }

    func testDeselectingOneOfTwoLeavesTheOtherAsTheOnlyCamera() {
        let s = state(main: "a", second: "b", arrangement: .sideBySide)
        guard case .change(let first) = RecordCameraRules.tap("a", state: s, off: false) else { return XCTFail() }
        XCTAssertEqual(first, CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["b"], camera2UID: "", arrangement: nil))
        guard case .change(let second) = RecordCameraRules.tap("b", state: s, off: false) else { return XCTFail() }
        XCTAssertEqual(second, CameraModeRules.Change(autoSwitchOn: false, cameraUIDs: ["a"], camera2UID: "", arrangement: nil))
    }

    func testDeselectingTheOnlyCameraTurnsTheCameraOff() {
        guard case .cameraOff = RecordCameraRules.tap("a", state: state(main: "a"), off: false) else { return XCTFail("off") }
    }

    // Spec: studio-recording R81.3
    func testAThirdCameraIsNotTakenAndSaysWhy() {
        let s = state(main: "a", second: "b", arrangement: .sideBySide)
        guard case .full(let note) = RecordCameraRules.tap("c", state: s, off: false) else { return XCTFail("capped") }
        XCTAssertEqual(note, RecordCameraRules.capNote)
        XCTAssertTrue(note.contains("two"))
    }

    // Spec: studio-recording R81.4
    func testLookControlsOnlyOnSelectedRowsAndOnlyWhenTheCameraIsOn() {
        XCTAssertTrue(RecordCameraRules.showsLook(rowSelected: true, cameraOff: false))
        XCTAssertFalse(RecordCameraRules.showsLook(rowSelected: false, cameraOff: false))
        XCTAssertFalse(RecordCameraRules.showsLook(rowSelected: true, cameraOff: true))
    }

    func testTheLookIsOneSettingAndTheNoteSaysSoWithTwoCameras() {
        XCTAssertNil(RecordCameraRules.lookNote(selectedCount: 1))
        XCTAssertNotNil(RecordCameraRules.lookNote(selectedCount: 2))
    }

    func testTheHeaderValueCountsTheSources() {
        XCTAssertEqual(RecordCameraRules.headerValue(selectedNames: []), "Off")
        XCTAssertEqual(RecordCameraRules.headerValue(selectedNames: ["FaceTime HD"]), "FaceTime HD")
        XCTAssertEqual(RecordCameraRules.headerValue(selectedNames: ["a", "b"]), "Two cameras")
    }

    // MARK: The one list: Macs' cameras plus paired phones (owner bug: a new phone never showed in the console)

    private func phone(_ id: String, _ name: String = "Sibhi\u{2019}s iPhone (Wi-Fi)", link: WifiLink) -> WifiDeviceRow {
        WifiDeviceRow(id: id, uid: Camera2Rules.wifiDeviceUID(id), name: name, kind: .phone, link: link)
    }
    private let mac = CameraSource(id: "mac", name: "MacBook Pro Camera", kind: .builtIn)

    func testOnlyAConnectedPhoneIsInTheList() {
        let list = RecordCameraRules.sources(devices: [mac], phones: [phone("p1", link: .connected), phone("p2", link: .ready)])
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list.last?.detail, "Connected")
    }

    func testAnAwayPhoneHasNoRow() {
        let list = RecordCameraRules.sources(devices: [mac], phones: [phone("p1", link: .notConnected)])
        XCTAssertEqual(list.map(\.id), ["mac"])
    }

    func testAnAwayPhoneDoesNotCountTowardTheCap() {
        let away = Camera2Rules.wifiDeviceUID("p1")
        let tap = RecordCameraRules.tap("c", state: state(main: away, second: "b"), off: false, hidden: [away])
        guard case .change(let c) = tap else { return XCTFail("one visible camera on: a second is allowed") }
        XCTAssertEqual(c.cameraUIDs, ["b"])
        XCTAssertEqual(c.camera2UID, "c")
    }

    func testTwoVisibleCamerasOnForgetTheAwayPhone() {
        let away = Camera2Rules.wifiDeviceUID("p1")
        let tap = RecordCameraRules.tap("c", state: state(main: "a", second: "b"), off: false, hidden: [away])
        guard case .full = tap else { return XCTFail("two visible are on: capped") }
        // Adding a visible camera while the phone is remembered writes only visible cameras: the phone is forgotten.
        guard case .change(let c) = RecordCameraRules.tap("c", state: state(main: away, second: "a"), off: false, hidden: [away]) else { return XCTFail() }
        XCTAssertEqual(c.cameraUIDs, ["a"])
        XCTAssertEqual(c.camera2UID, "c")
        XCTAssertFalse(c.cameraUIDs.contains(away) || c.camera2UID == away)
    }

    func testAReconnectedPhoneComesBackStillOn() {
        let uid = Camera2Rules.wifiDeviceUID("p1")
        let on = RecordCameraRules.selected(state(main: uid), off: false)
        XCTAssertEqual(on, [uid], "the choice is remembered while the phone is away")
        XCTAssertTrue(RecordCameraRules.sources(devices: [mac], phones: [phone("p1", link: .notConnected)]).filter { on.contains($0.id) }.isEmpty)
        let back = RecordCameraRules.sources(devices: [mac], phones: [phone("p1", link: .ready)])
        XCTAssertEqual(back.filter { on.contains($0.id) }.count, 1)
    }

    func testAPhoneListedTwiceShowsOnce() {
        let list = RecordCameraRules.sources(devices: [], phones: [phone("p1", link: .connected), phone("p1", link: .connected)])
        XCTAssertEqual(list.count, 1)
    }

    func testARemovedPhoneIsGone() {
        XCTAssertEqual(RecordCameraRules.sources(devices: [mac], phones: []).map(\.id), ["mac"])
    }

    func testNoCamerasAtAllIsAnEmptyList() {
        XCTAssertTrue(RecordCameraRules.sources(devices: [], phones: []).isEmpty)
    }

    func testOnlyAPhoneIsTheWholeList() {
        let list = RecordCameraRules.sources(devices: [], phones: [phone("p1", link: .ready)])
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(RecordCameraRules.detail(source: list[0], on: false), "Connected")
        XCTAssertEqual(RecordCameraRules.detail(source: list[0], on: true), "In the picture")
    }

    func testAnUnpluggedContinuityCameraIsSimplyNotListed() {
        let withIt = [mac, CameraSource(id: "c", name: "Sibhi\u{2019}s iPhone Camera", kind: .continuity)]
        XCTAssertEqual(RecordCameraRules.sources(devices: withIt, phones: []).count, 2)
        XCTAssertEqual(RecordCameraRules.sources(devices: [mac], phones: []).count, 1)
    }

    func testAWifiEntryAmongTheMacsCamerasIsNotListedTwice() {
        let stale = CameraSource(id: Camera2Rules.wifiDeviceUID("p1"), name: "x", kind: .phoneOverWiFi)
        let list = RecordCameraRules.sources(devices: [mac, stale], phones: [phone("p1", link: .connected)])
        XCTAssertEqual(list.count, 2)
    }

    func testAMacCameraDetail() {
        XCTAssertEqual(RecordCameraRules.detail(source: mac, on: true), "In the picture")
        XCTAssertEqual(RecordCameraRules.detail(source: mac, on: false), "Off")
    }
}
